// CI only: the loopback side of the unattended update proofs (test-update.* and
// test-updater.*). `serve` is a coordinator that answers each sync with at most
// one update and records the version that asked; in pull requests it also serves
// releases signed with the test key, never a release signing credential. The
// admin updater's feed is `<release base>/latest/releases.json`.
//
//   update-feed.js serve <port> <syncs.log> <offer.json> [releases dir]
//   update-feed.js stamp <source tree> <version> <release base> [--crash]
//   update-feed.js line <file> <line start> <new line>
//   update-feed.js sign <release dir> <version> <release base>
//   update-feed.js offer <releases.json> <platform>
//   update-feed.js wait <syncs.log> <version> <seconds>
//   update-feed.js steady <syncs.log> <first version> <last version>
const { createHash, createPrivateKey, createPublicKey, sign } = require('node:crypto');
const { appendFileSync, createReadStream, existsSync, readFileSync, readdirSync, statSync, writeFileSync } = require('node:fs');
const { createServer } = require('node:http');
const { join, normalize, sep } = require('node:path');

// The seed test-manifest.js signs with.
const seed = Buffer.from('0123456789abcdef0123456789abcdef');
const key = createPrivateKey({ key: Buffer.concat([Buffer.from('302e020100300506032b657004220420', 'hex'), seed]), format: 'der', type: 'pkcs8' });
const publicKey = createPublicKey(key).export({ format: 'der', type: 'spki' }).subarray(-32).toString('base64');
const sha256 = (bytes) => createHash('sha256').update(bytes).digest('hex');
const signed = (payload) => sign(null, Buffer.from(payload), key).toString('base64');

function replace(path, pattern, line) {
  const text = readFileSync(path, 'utf8');
  if (!pattern.test(text)) throw new Error(`${path} no longer matches ${pattern}`);
  writeFileSync(path, text.replace(pattern, line));
}

// A build-time seam for a test build: replaces the one line that starts with
// `start`, keeping its indentation. The product reads no override when it runs.
function line(path, start, replacement) {
  const lines = readFileSync(path, 'utf8').split('\n');
  const found = lines.flatMap((text, index) => (text.trimStart().startsWith(start) ? [index] : []));
  if (found.length !== 1) throw new Error(`${path}: ${found.length} lines start with ${start}, expected 1`);
  const text = lines[found[0]];
  lines[found[0]] = text.slice(0, text.length - text.trimStart().length) + replacement + (text.endsWith('\r') ? '\r' : '');
  writeFileSync(path, lines.join('\n'));
}

// A test build: its own version, the test key and loopback download addresses.
function stamp(tree, version, base, option) {
  const update = join(tree, 'agent', 'update.iyi');
  replace(join(tree, 'agent', 'sysinfo.iyi'), /^pub AGENT_VERSION = "[^"]+"$/m, `pub AGENT_VERSION = "${version}"`);
  replace(update, /^pub RELEASE_KEY_BASE64 = "[^"]+"$/m, `pub RELEASE_KEY_BASE64 = "${publicKey}"`);
  replace(update, /^pub RELEASE_BASE = "[^"]+"$/m, `pub RELEASE_BASE = "${base}"`);
  replace(join(tree, 'coordinator', 'releases.iyi'), /^pub RELEASE_FEED_URL = "[^"]+"$/m, `pub RELEASE_FEED_URL = "${base}/latest/releases.json"`);
  // A release that installs and reports its version, then dies every time it runs.
  if (option === '--crash') {
    replace(join(tree, 'cmd', 'good_runner', 'main.iyi'), /^( +)rolled_back = note_agent_start\([^\n]*\n(?:[^\n]*\n)*?\1end\r?\n/m, '$&  return 70\n');
  }
}

// Signs a release-shaped directory in place, as sign-and-publish does.
function signRelease(dir, version, base) {
  const url = (name) => `${base}/v${version}/${name}`;
  let manifest = `ghcr.io/example/job@sha256:${sha256(version)}\n`;
  const helper = join(dir, 'gr-vz-macos-arm64');
  if (existsSync(helper)) {
    const recipe = `${JSON.stringify({ base_key: `proof-${version}`, xcode_build: '0', helper_sha256: sha256(readFileSync(helper)), tools_sha256: sha256(readFileSync(join(dir, 'macos-tools.img'))) })}\n`;
    writeFileSync(join(dir, 'macos-recipe.json'), recipe);
    manifest += `goodrunner.dev/macos-arm64@sha256:${sha256(recipe)}\n`;
  }
  writeFileSync(join(dir, 'images.manifest'), manifest);
  writeFileSync(join(dir, 'images.manifest.sig'), signed(`good-runner-images-v1\n${manifest}`));
  const releases = {};
  for (const name of readdirSync(dir)) {
    if (!/^(good-runner|gr-engine|gr-app)-/.test(name) || name.endsWith('.update.json')) continue;
    const update = { version, url: url(name), sha256: sha256(readFileSync(join(dir, name))) };
    update.signature = signed(`good-runner-update-v1\n${version}\n${update.url}\n${update.sha256}`);
    writeFileSync(join(dir, `${name}.update.json`), JSON.stringify(update));
    const platform = /^good-runner-(.+?)(\.exe)?$/.exec(name);
    if (platform) releases[platform[1]] = update;
  }
  writeFileSync(join(dir, 'releases.json'), JSON.stringify(releases));
}

function serve(port, log, offer, releases) {
  createServer((request, response) => {
    let body = '';
    request.setEncoding('utf8');
    request.on('data', (chunk) => { body += chunk; });
    request.on('end', () => {
      if (request.method === 'POST' && request.url === '/v1/machine/sync') {
        const machine = /\bm=([^,]+)/.exec(request.headers.authorization || '')?.[1] ?? '';
        const sync = JSON.parse(body);
        appendFileSync(log, `${JSON.stringify({ at: Date.now(), machine, version: sync.agent_version, gap: sync.gap })}\n`);
        const update = existsSync(offer) ? JSON.parse(readFileSync(offer, 'utf8')) : undefined;
        response.writeHead(200, { 'content-type': 'application/json' });
        response.end(JSON.stringify({ retry_ms: 1000, observed_ip: '127.0.0.1', start: [], stop: [], update }));
        return;
      }
      const prefix = '/releases/download/';
      if (releases && request.method === 'GET' && request.url.startsWith(prefix)) {
        const file = normalize(join(releases, request.url.slice(prefix.length)));
        if (file.startsWith(normalize(releases) + sep) && existsSync(file) && statSync(file).isFile()) {
          response.writeHead(200, { 'content-length': statSync(file).size });
          createReadStream(file).pipe(response);
          return;
        }
      }
      response.writeHead(404).end();
    });
  }).listen(Number(port), '127.0.0.1');
}

const syncs = (log) => (existsSync(log) ? readFileSync(log, 'utf8').split('\n').filter(Boolean).map((line) => JSON.parse(line)) : []);

function wait(log, version, seconds) {
  const deadline = Date.now() + Number(seconds) * 1000;
  const poll = () => {
    const last = syncs(log).at(-1);
    if (last?.version === version) return;
    if (Date.now() > deadline) {
      console.error(`no sync from version ${version} after ${seconds} s; last was ${last?.version ?? 'none'}`);
      process.exitCode = 1;
      return;
    }
    setTimeout(poll, 1000);
  };
  poll();
}

// One machine asked as the first version, then as the last, and still does.
function steady(log, first, last) {
  const all = syncs(log);
  const latest = all.at(-1);
  if (!all.some((s) => s.version === first)) throw new Error(`no sync from version ${first}`);
  if (latest?.version !== last) throw new Error(`the last sync is from ${latest?.version ?? 'nothing'}, not ${last}`);
  if (Date.now() - latest.at > 45000) throw new Error('the machine stopped syncing');
  if (new Set(all.map((s) => s.machine)).size !== 1) throw new Error('more than one machine synced');
}

const commands = {
  serve,
  stamp,
  line,
  sign: signRelease,
  offer: (releases, platform) => {
    const update = JSON.parse(readFileSync(releases, 'utf8'))[platform];
    if (!update) throw new Error(`${releases} names no ${platform}`);
    process.stdout.write(JSON.stringify(update));
  },
  wait,
  steady,
};
const [command, ...args] = process.argv.slice(2);
if (!commands[command]) throw new Error(`unknown command ${command}`);
commands[command](...args);
