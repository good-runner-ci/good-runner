"use strict";
const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];
const copy = (v) => JSON.parse(JSON.stringify(v));
const plural = (n, one, many = one + "s") => `${n} ${n === 1 ? one : many}`;
const list = (a) => (a.length < 2 ? a.join("") : a.slice(0, -1).join(", ") + " and " + a[a.length - 1]);
const T = (s) => `<span class="typed">${s}</span>`;
const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
const fp = (s) => `<span class="fp typed">${s.split(" ").map((g) => `<span>${g}</span>`).join("")}</span>`;
const icon = {
  up: `<svg width="20" height="20" viewBox="0 0 20 20" aria-hidden="true"><path d="M4 12l6-6 6 6"/></svg>`,
  down: `<svg width="20" height="20" viewBox="0 0 20 20" aria-hidden="true"><path d="M4 8l6 6 6-6"/></svg>`,
  grip: `<svg width="20" height="20" viewBox="0 0 20 20" aria-hidden="true"><path d="M3 5h14M3 10h14M3 15h14"/></svg>`,
  less: `<svg width="18" height="18" viewBox="0 0 18 18" aria-hidden="true"><path d="M3 9h12"/></svg>`,
  more: `<svg width="18" height="18" viewBox="0 0 18 18" aria-hidden="true"><path d="M3 9h12M9 3v12"/></svg>`,
};

/* State ------------------------------------------------------------- */
let S;
function fresh() {
  S = {
    signedIn: false, suspended: false,
    order: ["iyilang/iyi", "brightwater/flood-gauge", "jwaldrip/good-runner", "kerbline/routes", "old-quarry/members"],
    machines: copy(MACHINES), runs: copy(RUNS), mine: copy(MINE), donors: copy(DONORS),
    invites: ["eastgate/intake"], asked: [], blocked: [], noticeAt: "3 Dec 2026",
    ok: { "old-quarry/members": {} }, // repo -> machine -> approved
    query: "", onlyMine: false, run: null, enrol: "code", enrolErr: "", errRepo: "",
    label: "linux-arm64",
  };
}
const live = (m) => !S.suspended && !m.offline && m.state === "active" && !m.paused && !m.draining;
const allowed = (repo, name) => (REPOS[repo].help === "public" && !REPOS[repo].private) || !!(S.ok[repo] || {})[name];
const queued = (repo) => Object.values(REPOS[repo].queue).reduce((a, b) => a + b, 0);
const waitingOn = (repo) => REPOS[repo].invitedBy || "a maintainer";

// The spec's rule: highest ranked repo first, oldest job first, only labels this machine offers.
function plan() {
  const left = Object.fromEntries(S.order.map((r) => [r, { ...REPOS[r].queue }]));
  const next = {};
  for (const [name, m] of Object.entries(S.machines)) {
    if (!live(m)) continue;
    for (const r of S.order) {
      const os = m.offers.find((o) => left[r][o] > 0 && allowed(r, name));
      if (os) { left[r][os]--; next[name] = { repo: r, os }; break; }
    }
  }
  return next;
}
function standing(repo, next) {
  const q = REPOS[repo].queue;
  if (!queued(repo)) return "Nothing queued";
  const mine = Object.entries(S.machines).filter(([, m]) => m.offers.some((o) => q[o] > 0));
  if (!mine.length) return Object.keys(S.machines).length ? "None of your machines can run these jobs" : "Waiting for you to add a machine";
  const can = mine.filter(([n]) => allowed(repo, n));
  if (!can.length) return `Waiting for ${T(waitingOn(repo))} to approve ${list(mine.map(([n]) => T(n)))}`;
  const up = can.filter(([, m]) => live(m));
  if (S.suspended) return "On hold while your account is suspended";
  if (!up.length) return "Waiting for one of your machines to come back";
  const first = up.filter(([n]) => next[n] && next[n].repo === repo).map(([n]) => T(n));
  if (first.length) return `Next on ${list(first)}`;
  const ahead = [];
  for (const r of S.order) {
    if (r === repo) break;
    if (up.some(([n, m]) => allowed(r, n) && m.offers.some((o) => q[o] > 0 && REPOS[r].queue[o] > 0))) ahead.push(T(r));
  }
  if (ahead.length > 2) return `Waiting behind ${ahead[0]} and ${ahead.length - 1} more`;
  return ahead.length ? `Waiting behind ${list(ahead)}` : "Waiting for a free machine";
}
function stateOf(m) {
  if (S.suspended) return ["Stopped: account suspended", "froze"];
  if (m.state === "frozen") return ["Frozen: its key was copied", "froze"];
  if (m.offline) return [`Offline since ${m.seen}`, "off"];
  if (m.noshow) return ["Paused after three no-shows", "off"];
  if (m.paused) return ["Paused by you", "off"];
  if (m.draining) return [m.running.length ? `Draining: ${plural(m.running.length, "job")} to finish` : "Drained: taking no new jobs", "off"];
  if (!m.offers.length) return ["Can't take jobs yet: no VM support", "off"];
  if (m.running.length) return [`Running ${plural(m.running.length, "job")}, ${plural(m.slots - m.running.length, "slot")} free`, ""];
  return ["Idle, ready for a job", ""];
}
const pic = (m, small = true, cls = "") => `<div class="pic ${cls}" style="--img:var(--p-${m.photo}${small ? "-s" : ""})" role="img" aria-label="${m.hw}"></div>`;
const isolation = (m) => (m.isolation === "vm" ? `Throwaway VM per job, ${m.driver}` : m.isolation === "host" ? "Bare metal, no VM" : "None available");

/* Frame ------------------------------------------------------------- */
const DONOR_NAV = [["#/repos", "My repos"], ["#/find", "Find repos"], ["#/machines", "Machines"], ["#/activity", "Activity"]];
const MAINT_NAV = [["#/setup", "Repo setup"], ["#/donors", "Donors"]];

function frame(side, route, body) {
  const nav = side === "donor" ? DONOR_NAV : MAINT_NAV;
  const waiting = Object.values(S.donors).reduce((n, d) => n + d.pending.length, 0);
  return `
  <nav class="sides" aria-label="Side">
    <a href="#/repos" ${side === "donor" ? 'aria-current="true"' : ""}>For donors</a>
    <a href="#/setup" ${side === "maint" ? 'aria-current="true"' : ""}>For maintainers</a>
  </nav>
  <a class="under" href="${side === "donor" ? "#/setup" : "#/repos"}"><span>${side === "donor" ? "For maintainers" : "For donors"}</span></a>
  <div class="sheet">
    <header class="top">
      <a class="mark" href="#/">good-runner</a>
      <nav class="nav" aria-label="Pages">${nav.map(([h, t]) => `<a href="${h}" ${route.startsWith(h) ? 'aria-current="page"' : ""}>${t}${h === "#/donors" && waiting ? ` (${waiting})` : ""}</a>`).join("")}</nav>
      <div class="who">${T(ME)}<button type="button" class="link" data-act="signout">Sign out</button></div>
    </header>
    ${S.suspended ? `<section class="halt" role="alert">
      <h2>Your account is suspended</h2>
      <p>A maintainer reported a machine on this account on 20 Dec 2026. Your machines take no new jobs and the jobs they were running have been stopped. Your ranked list is kept.</p>
      <button type="button" class="btn" data-act="appeal">Write to the maintainer of good-runner</button>
    </section>` : ""}
    <main>${body}</main>
  </div>`;
}

/* 1. Landing --------------------------------------------------------- */
function landing() {
  const enter = `<button type="button" class="btn" data-act="signin">Sign in with GitHub</button>`;
  return `
  <nav class="sides" aria-label="Side"><a href="#/" aria-current="true">For donors</a><a href="#/setup">For maintainers</a></nav>
  <a class="under" href="#/setup"><span>For maintainers</span></a>
  <div class="sheet">
    <div class="hero">
      <img src="${IMG.hero}" alt="A small desktop computer sitting idle on a bookshelf between old books, a jar of screws and a lamp">
      <header class="top"><a class="mark" href="#/">good-runner</a><div class="who">${enter}</div></header>
      <div class="say1">
        <h1 tabindex="-1">Dedicate your idle hardware to the repos you choose</h1>
        <div class="side">
          <p>good-runner turns a machine you aren't using into a GitHub Actions runner. You pick the repos and put them in order. Each job runs in a throwaway VM that is destroyed when the job ends.</p>
        </div>
      </div>
    </div>
    <section class="kinds">
      <h2>What your machine can do</h2>
      <div class="g">
        <figure class="k1"><img src="${IMG.tower}" alt="A tower computer in a garage beside a bicycle wheel"><figcaption><h3>Linux with KVM</h3><p>Linux x64 jobs, each in its own VM.</p></figcaption></figure>
        <figure class="k2"><img src="${IMG.mini}" alt="A small desktop computer on a workbench"><figcaption><h3>Apple silicon Mac, macOS 26 or later</h3><p>Linux arm64 jobs, each in its own VM. macOS jobs for repos you name, once you have read the Apple licence warning.</p></figcaption></figure>
        <figure class="k3"><img src="${IMG.desk}" alt="A gaming computer under a tidy desk"><figcaption><h3>Windows Pro or better, with Hyper-V</h3><p>Linux x64 jobs, each in its own VM.</p></figcaption></figure>
        <figure class="k4"><img src="${IMG.laptop}" alt="An old laptop on a cardboard box"><figcaption><h3>Linux without KVM</h3><p>Only without a VM, and only after you accept the bare-metal warning.</p></figcaption></figure>
        <p class="cant">Intel Macs and Windows Home can't take part. good-runner doesn't build for Intel Macs, and Windows Home has no Hyper-V.</p>
      </div>
    </section>
    <section class="life">
      <h2>What happens to one job</h2>
      <ol>
        <li><b>1</b><div>A workflow asks for a good-runner label.<code>runs-on: good-runner/linux-arm64/\${{ github.run_id }}</code></div></li>
        <li><b>2</b><div>An idle machine checks in and gets a job from the highest repo on its owner's list.</div></li>
        <li><b>3</b><div>The machine starts a VM with no network card. Connections go through good-runner, which refuses your home network.</div></li>
        <li><b>4</b><div>The runner inside the VM runs the steps and sends the logs to GitHub. This site never sees them.</div></li>
        <li><b>5</b><div>The VM and its disk are destroyed.</div></li>
        <li><b>6</b><div>The run is listed on your activity page, with a link to it on GitHub.</div></li>
      </ol>
    </section>
    <section class="pair">
      <div>
        <h2>What a donor accepts</h2>
        <ul>
          <li>The jobs run code you haven't read.</li>
          <li>They use your internet connection and can see your public IP address.</li>
          <li>good-runner sandboxes jobs as well as it can. There are no guarantees.</li>
        </ul>
        ${enter}
      </div>
      <div>
        <h2>What a maintainer accepts</h2>
        <ul>
          <li>The machine's owner can read the code, the job's ${T("GITHUB_TOKEN")} and its secrets.</li>
          <li>They can fake results or poison caches.</li>
          <li>good-runner sandboxes jobs as well as it can. There are no guarantees.</li>
        </ul>
        <a class="btn" href="#/setup">Set up a repo</a>
      </div>
    </section>
    <footer><a href="#" data-out="github.com/jwaldrip/good-runner">Source on GitHub, Apache-2.0</a><a href="#" data-act="appeal">Report abuse</a></footer>
  </div>`;
}

/* 3. My repos --------------------------------------------------------- */
function repos() {
  if (!S.order.length) return `
    <h1 tabindex="-1">You haven't picked a repo yet</h1>
    <div class="empty"><div><p class="lede">Your machines only ever take jobs from repos on this list. Pick one, then put the rest in the order you care about.</p>
      <div class="row"><a class="btn" href="#/find">Find a repo</a>${Object.keys(S.machines).length ? "" : `<a class="btn plain" href="#/machines/add">Add a machine</a>`}</div></div>
      ${pic({ photo: "laptop", hw: "An old laptop on a cardboard box" }, false)}</div>`;
  const next = plan();
  const running = Object.values(S.machines).flatMap((m) => (S.suspended ? [] : m.running));
  const names = Object.keys(S.machines);
  const rows = S.order.map((r, i) => {
    const run = running.filter((j) => j.repo === r).length;
    const boxes = [...Array(run)].map(() => `<i class="run"></i>`).join("") + Object.entries(REPOS[r].queue).map(([os, n]) => {
      const able = Object.values(S.machines).some((m) => m.offers.includes(os));
      return `<i class="${able ? "" : "no"}"></i>`.repeat(n);
    }).join("");
    const words = [run ? `${run} running` : "", ...Object.entries(REPOS[r].queue).map(([os, n]) => `${n} ${OS_NAMES[os]}`)].filter(Boolean).join(", ");
    return `<li data-repo="${r}">
      <div class="n" aria-label="Rank ${i + 1}">${i + 1}</div>
      <div><h2>${r}</h2><p class="about">${REPOS[r].about}${REPOS[r].private ? ". Private repo" : ""}</p>
        <p class="say">${standing(r, next)}</p>
        ${boxes ? `<div class="marks">${boxes}<span>${words}</span></div>` : ""}</div>
      <div class="move">
        <button type="button" data-act="up" data-v="${i}" data-f="up-${r}" aria-label="Move ${r} up" ${i ? "" : "disabled"}>${icon.up}</button>
        <button type="button" data-act="down" data-v="${i}" data-f="down-${r}" aria-label="Move ${r} down" ${i < S.order.length - 1 ? "" : "disabled"}>${icon.down}</button>
        <button type="button" class="grip" data-f="grip-${r}" aria-label="Drag ${r}, or use the arrow keys">${icon.grip}</button>
        <button type="button" class="link" data-act="leave" data-v="${r}" data-f="leave-${r}">Stop helping</button>
      </div></li>`;
  }).join("");
  const anyLive = Object.values(S.machines).some((m) => live(m) && m.offers.length);
  return `
    <h1 tabindex="-1">Repos your machines work for</h1>
    <p class="lede">A free machine takes the oldest job it can run from the highest repo on this list. A repo lower down can wait as long as the ones above it stay busy.</p>
    <div class="split">
      <div><ol class="rank">${rows}</ol>
        <div class="legend"><span class="marks"><i class="run"></i><span>Running on your machines</span></span><span class="marks"><i></i><span>Queued</span></span><span class="marks"><i class="no"></i><span>Queued, but none of your machines can run it</span></span></div>
        <a class="btn plain" style="margin-top:26px" href="#/find">Find another repo</a></div>
      <aside class="next" aria-live="polite">
        <h2>${anyLive ? "When a slot frees up" : names.length ? "None of your machines is taking jobs" : "No machines yet"}</h2>
        <ul>${names.length ? names.map((n) => {
          const m = S.machines[n], st = stateOf(m), x = next[n];
          return `<li>${pic(m, true, st[1])}<div><strong>${n}</strong>${live(m) && m.offers.length ? (x ? `Takes a ${OS_NAMES[x.os]} job from ${T(x.repo)}` : "Has nothing to take from this list") : st[0]}</div></li>`;
        }).join("") : `<li style="display:block">Add a machine and it starts at the top of this list.<br><a href="#/machines/add">Add a machine</a></li>`}</ul>
      </aside>
    </div>`;
}

/* 2. Find repos ------------------------------------------------------- */
function find() {
  return `
    <h1 tabindex="-1">Find repos to help</h1>
    <div class="search"><label class="field">Search public repos<input type="search" id="q" data-f="q" value="${esc(S.query)}" placeholder="Name or what it does"></label>
      <label class="tick"><input type="checkbox" data-act="onlymine" data-f="onlymine" ${S.onlyMine ? "checked" : ""}><span>Only repos with jobs my machines can run now</span></label></div>
    <ul class="found" id="found">${results()}</ul>
    <section class="sec"><h2>Private repos that invited you</h2>
      <p>Private repos are never listed or searchable here. A maintainer has to invite ${T(ME)} by name.</p>
      <ul class="found">${S.invites.length ? S.invites.map((r) => `<li><div><h3>${r}</h3><p>${REPOS[r].about}</p></div><p>Invited by ${T(waitingOn(r))}, who then approves each of your machines.</p><a class="btn" href="#/notice/${r}">Read and accept</a></li>`).join("") : `<li><p>No invitations are waiting for you.</p></li>`}</ul></section>`;
}
function results() {
  const q = S.query.trim().toLowerCase();
  const offers = Object.values(S.machines).flatMap((m) => m.offers);
  const hit = Object.entries(REPOS).filter(([r, d]) => !d.private && !S.blocked.includes(r) && (r + " " + d.about).toLowerCase().includes(q) && (!S.onlyMine || Object.keys(d.queue).some((o) => offers.includes(o))));
  if (!hit.length) return `<li><div><h3>No public repo matches${q ? ` "${esc(S.query)}"` : ""}</h3><p>Private repos never appear in search. Ask the maintainer to invite you by your GitHub login.</p></div></li>`;
  return hit.map(([r, d]) => {
    const words = Object.entries(d.queue).map(([o, n]) => `${n} ${OS_NAMES[o]}`).join(", ");
    const rank = S.order.indexOf(r);
    const act = rank >= 0 ? `<p>Number ${rank + 1} on your list</p>` : S.asked.includes(r) ? `<p>Waiting for the maintainer's answer</p>`
      : d.help === "public" ? `<button type="button" class="btn" data-act="commit" data-v="${r}" data-f="c-${r}">Add to my list</button>`
      : `<button type="button" class="btn plain" data-act="ask" data-v="${r}" data-f="c-${r}">Ask to help</button>`;
    return `<li><div><h3>${r}</h3><p>${d.about}</p></div><p>${words ? `Queued now: ${words}` : "Nothing queued now"}<br>${d.help === "public" ? "Takes help from any donor" : "Only donors the maintainer approves"}</p>${act}</li>`;
  }).join("");
}

/* Donor notice -------------------------------------------------------- */
function donorNotice(repo) {
  const d = REPOS[repo]; if (!d) return missing();
  return `<div class="notice"><a class="back" href="#/find">Back to find repos</a>
    <h1 tabindex="-1">Before ${S.noticeAt ? "" : "your first "}job${S.noticeAt ? "s from a private repo run" : " runs"}</h1>
    <p class="lede">Donor notice, version 1. You are adding ${T(repo)}.</p>
    <ul class="terms">
      <li><h2>Jobs run code you haven't read</h2><p>good-runner puts each job in a VM with no network card and destroys the VM afterwards.</p></li>
      <li><h2>There are no guarantees</h2><p>good-runner sandboxes jobs as well as it can. There are no guarantees, for you or for the project.</p></li>
      <li><h2>Jobs use your connection</h2><p>They can reach public addresses on ports 80 and 443, and they can see your public IP address. good-runner refuses connections to your home network. You see a link to every run and can block a repo at any time.</p></li>
      <li><h2>You can see what the job sees</h2><p>As the machine's owner you can read the code and secrets of the jobs it runs. ${d.private ? "The maintainer is told this before approving your machine." : "The maintainer was told this before turning on public help."}</p></li>
      ${d.private ? `<li><h2>This repo is private</h2><p>${T(waitingOn(repo))} approves each machine separately. good-runner's connection to GitHub uses iyi's own TLS, which has not been independently audited.</p></li>` : ""}
    </ul>
    <div class="sign"><label class="tick"><input type="checkbox" data-gate="go"><span>I have read this and I accept it for my machines.</span></label>
      <div class="row"><button type="button" class="btn" id="go" disabled data-act="acceptdonor" data-v="${repo}">Add ${repo} to my list</button><a class="link" href="#/find">Don't add it</a></div></div></div>`;
}

/* Machines ------------------------------------------------------------ */
function machines() {
  const names = Object.keys(S.machines);
  if (!names.length) return `<h1 tabindex="-1">You haven't added a machine yet</h1>
    <div class="empty"><div><p class="lede">Any Apple silicon Mac, Linux PC or Windows Pro PC that sits idle for part of the day will do. Each one gets its own key, limits and hours.</p><div class="row"><a class="btn" href="#/machines/add">Add a machine</a></div></div>
    ${pic({ photo: "rack", hw: "Servers in a coat closet" }, false)}</div>`;
  return `<div class="row" style="justify-content:space-between"><h1 tabindex="-1">Your machines</h1><a class="btn" href="#/machines/add">Add a machine</a></div>
    <ul class="wall">${names.map((n) => {
      const m = S.machines[n], st = stateOf(m);
      return `<li><a href="#/machines/${n}">${pic(m, true, st[1])}<div><h2>${n}</h2><p>${m.hw}, ${m.os}</p></div><div><p class="state ${st[1] === "froze" ? "red" : ""}">${st[0]}</p><p>${m.offers.length ? "Runs " + list(m.offers.map((o) => OS_NAMES[o])) + " jobs" : "Runs nothing until you choose how"}</p></div></a></li>`;
    }).join("")}</ul>`;
}

function addMachine() {
  const e = ENROL;
  if (S.enrol === "done") return `<h1 tabindex="-1">${T(e.name)} is on your list of machines</h1>
    <p class="lede">It starts taking jobs from ${S.order[0] ? T(S.order[0]) : "the first repo you pick"} straight away, within the limits it came with.</p>
    <div class="row" style="margin-top:26px"><a class="btn" href="#/machines/${e.name}">Set its limits and hours</a>${S.order.length ? "" : `<a class="btn plain" href="#/find">Pick a repo</a>`}<a class="link" href="#/machines">All machines</a></div>`;
  const shown = `<div><div class="screen" aria-label="What the machine shows">
      good-runner enrol<br><br>Enter this code at goodrunner.dev/machines/add<b>KWDR-7Q4M</b>It expires in 10 minutes.<br><br>Key fingerprint<br>${fp(e.fp)}</div>
      <p class="soft" style="margin-top:12px">What the new machine shows on its own screen</p></div>`;
  if (S.enrol === "match") return `<h1 tabindex="-1">Is this your machine?</h1>
    <div class="add"><div>
      <dl class="facts"><dt>Name</dt><dd>${T(e.name)}</dd><dt>System</dt><dd>${e.os}, ${OS_NAMES[e.platform]}</dd><dt>Size</dt><dd>${e.cpus} CPUs, ${e.mem} GB memory</dd><dt>good-runner</dt><dd>${T(e.agent)}</dd><dt>Fingerprint</dt><dd>${fp(e.fp)}</dd></dl>
      <p style="margin-top:22px">Compare the fingerprint with the one on the machine. If a single group differs, this isn't your machine, so don't add it.</p>
      <div class="row" style="margin-top:18px"><button type="button" class="btn" data-act="enrolyes">It matches, add this machine</button><button type="button" class="btn stop" data-act="enrolno">It doesn't match</button></div>
    </div>${shown}</div>`;
  return `<h1 tabindex="-1">Add a machine</h1>
    <div class="add"><div>
      <ol class="how"><li>Install good-runner on the machine and run ${T("good-runner enrol")}.</li><li>Type the code it shows.</li><li>Check that the fingerprint here is the one on its screen.</li></ol>
      <label class="field code">Code from the machine<input type="text" id="code" data-f="code" maxlength="9" autocomplete="off" autocapitalize="characters" spellcheck="false" aria-describedby="codeerr"></label>
      <p class="err" id="codeerr" role="alert">${S.enrolErr}</p>
      <button type="button" class="btn" style="margin-top:14px" data-act="code">Look up this machine</button>
    </div>${shown}</div>`;
}

const HOURS = { all: [...Array(24).keys()], nights: [0, 1, 2, 3, 4, 5, 6, 19, 20, 21, 22, 23], custom: null };
const hoursOf = (m) => m.set || HOURS[m.hours] || HOURS.all;
function stepper(n, key, label, unit, min, max, by) {
  const v = S.machines[n][key];
  return `<div><strong>${label}</strong><div class="step"><button type="button" data-act="step" data-v="${n}|${key}|${-by}|${min}|${max}" data-f="${key}-" aria-label="Less: ${label}">${icon.less}</button><output>${v}${unit}</output><button type="button" data-act="step" data-v="${n}|${key}|${by}|${min}|${max}" data-f="${key}+" aria-label="More: ${label}">${icon.more}</button></div></div>`;
}
function machine(n) {
  const m = S.machines[n]; if (!m) return missing();
  const st = stateOf(m), on = hoursOf(m), frozen = m.state === "frozen";
  const jobs = S.suspended ? [] : m.running;
  const why = frozen ? `<p class="lede">At 12:46 a request arrived carrying an older sequence number than the last one. That means two copies of this machine's key exist, so both were frozen and its running job was stopped. Every maintainer who approved it has been told.</p>
      <p style="margin-top:12px">A frozen key can't be used again. Revoke it, find out who copied it, then add the machine with a new key.</p>
      <div class="row" style="margin-top:20px"><button type="button" class="btn stop solid" data-act="revoke" data-v="${n}">Revoke this key</button></div>`
    : m.offline ? `<p class="lede">It hasn't checked in since ${m.seen}. If it's switched off or asleep, it picks up where your list is when it wakes. Nothing is waiting on it.</p>`
    : m.noshow ? `<p class="lede">Three jobs in a row were offered to this machine and none of them started, so good-runner stopped offering. Check that it can still start a VM, then resume it.</p><div class="row" style="margin-top:20px"><button type="button" class="btn" data-act="resume" data-v="${n}">Resume</button></div>`
    : m.isolation === "none" ? `<p class="lede">This machine has no ${T("/dev/kvm")}, so good-runner can't start a VM on it. It stays idle unless you let jobs run directly on it.</p><div class="row" style="margin-top:20px"><a class="btn plain" href="#/machines/${n}/bare-metal">Read the bare-metal warning</a></div>`
    : jobs.length ? `<ul style="margin-top:16px">${jobs.map((j) => `<li style="padding:10px 0;border-top:2px solid">${T(j.repo)}<br>${j.job}, ${j.mins} minutes so far<br><a href="#" data-out="github.com/${j.repo}/actions/runs/${j.run}">Run ${j.run} on GitHub</a></li>`).join("")}</ul>` : "";
  const settings = frozen ? "" : `
    <section class="panel"><h2>How jobs run</h2><div>
      <p><strong>${isolation(m)}.</strong> ${m.isolation === "vm" ? "The VM has no network card and none of your folders. It is destroyed when the job ends." : m.isolation === "host" ? "Jobs can read your files and reach your home network. You accepted this on " + TODAY + "." : ""}</p>
      ${m.isolation === "host" ? `<button type="button" class="btn plain" data-act="hostoff" data-v="${n}">Stop running jobs on bare metal</button>` : m.isolation === "vm" ? `<a class="link" href="#/machines/${n}/bare-metal">Run jobs without a VM</a>` : ""}
      ${m.platform === "macos-arm64" ? `<p>${m.macos ? `<strong>macOS jobs are on</strong> for ${list(m.macos.map(T))}. You accepted Apple licence warning version 1.` : "<strong>macOS jobs are off.</strong> Apple's licence may not allow them."}</p>${m.macos ? `<button type="button" class="btn plain" data-act="macoff" data-v="${n}">Turn off macOS jobs</button>` : `<a class="link" href="#/machines/${n}/macos-jobs">Read the Apple licence warning</a>`}` : ""}
    </div></section>
    <section class="panel"><h2>Limits</h2><div><div class="limits">
      ${stepper(n, "slots", "Jobs at once", "", 1, 8, 1)}${stepper(n, "useCpus", "CPUs", ` of ${m.cpus}`, 1, m.cpus, 1)}${stepper(n, "useMem", "Memory", ` of ${m.mem} GB`, 2, m.mem, 2)}${stepper(n, "useDisk", "Disk", ` of ${m.disk} GB`, 20, m.disk, 20)}</div>
      <p style="margin-top:16px">A job is stopped after 60 minutes, or 360 minutes if the repo's maintainer approved this machine.</p></div></section>
    <section class="panel"><h2>Hours it takes jobs</h2><div>
      <p>${on.length === 24 ? "All day" : on.length ? plural(on.length, "hour") + " a day" : "Never"}, in this machine's own time. A job that has started is left to finish.</p>
      <div class="hours" role="group" aria-label="Hours">${[...Array(24).keys()].map((h) => `<button type="button" data-act="hour" data-v="${n}|${h}" data-f="h${h}" aria-pressed="${on.includes(h)}" aria-label="${h}:00 to ${h + 1}:00">${h}</button>`).join("")}</div>
      <div class="row"><button type="button" class="link" data-act="preset" data-v="${n}|all" data-f="pa">All day</button><button type="button" class="link" data-act="preset" data-v="${n}|nights" data-f="pn">Nights only</button></div></div></section>
    <section class="panel"><h2>Stop it</h2><ul class="stops">
      ${m.paused || m.draining ? `<li><button type="button" class="btn" data-act="resume" data-v="${n}" data-f="res">Resume</button><p>Takes jobs again from the top of your list.</p></li>` : `
      <li><button type="button" class="btn plain" data-act="drain" data-v="${n}" data-f="dr">Drain</button><p>Finishes the jobs it's running, then takes no more.</p></li>
      <li><button type="button" class="btn plain" data-act="pause" data-v="${n}" data-f="pau">Pause</button><p>Stops the jobs it's running now and takes no more. The maintainers have to rerun those jobs.</p></li>`}
      <li><button type="button" class="btn stop" data-act="revoke" data-v="${n}" data-f="rev">Revoke</button><p>Ends this machine's key for good. To use the machine again you add it again.</p></li></ul></section>`;
  return `<a class="back" href="#/machines">Back to your machines</a>
    <div class="machine"><div><h1 tabindex="-1">${n}</h1><p class="state ${st[1] === "froze" ? "red" : ""}">${st[0]}</p>${why}
      <dl class="facts"><dt>Machine</dt><dd>${m.hw}, ${m.os}</dd><dt>Runs</dt><dd>${m.offers.length ? list(m.offers.map((o) => OS_NAMES[o])) : "Nothing yet"}</dd><dt>Isolation</dt><dd>${isolation(m)}</dd><dt>Approved by</dt><dd>${(m.approved || []).length ? m.approved.map(T).join("<br>") : "No maintainer yet"}</dd><dt>Fingerprint</dt><dd>${fp(m.fp)}</dd></dl></div>
      ${pic(m, false, st[1])}</div>${settings}`;
}

/* 6. Bare metal ------------------------------------------------------- */
function bareMetal(n) {
  const m = S.machines[n]; if (!m) return missing();
  return `<div class="notice warn"><a class="back" href="#/machines/${n}">Back to ${n}</a>
    <h1 tabindex="-1">Without a VM, a job can do anything this computer can</h1>
    <p class="lede">You are about to let jobs run directly on ${T(n)}. They run code from people you don't know, and nothing stands between that code and the rest of the machine.</p>
    <table class="compare"><thead><tr><td></td><th>In a VM</th><th>On bare metal</th></tr></thead><tbody>
      <tr><th>Your files</th><td data-k="In a VM">Not visible to the job</td><td data-k="On bare metal">The job can read, change or delete them</td></tr>
      <tr><th>Your home network</th><td data-k="In a VM">Refused by good-runner</td><td data-k="On bare metal">The job can reach your router and other devices</td></tr>
      <tr><th>After the job</th><td data-k="In a VM">The VM and its disk are destroyed</td><td data-k="On bare metal">Whatever the job left behind stays, and can keep running</td></tr>
      <tr><th>Saved logins and keys</th><td data-k="In a VM">Not visible to the job</td><td data-k="On bare metal">The job can copy them</td></tr></tbody></table>
    <p style="margin-top:26px">Only do this on a machine you would be willing to wipe, with nothing on it you mind losing. There are no guarantees.</p>
    <div class="sign"><label class="field">Type ${T(n)} to accept this<input type="text" id="typed" data-match="${n}" data-gate-for="go" autocomplete="off" spellcheck="false"></label>
      <div class="row"><button type="button" class="btn stop solid" id="go" disabled data-act="hoston" data-v="${n}">Run jobs on bare metal</button><a class="link" href="#/machines/${n}">Keep it off</a></div></div></div>`;
}

/* 7. Apple licence ---------------------------------------------------- */
function appleNotice(n) {
  const m = S.machines[n]; if (!m || m.platform !== "macos-arm64") return missing();
  return `<div class="notice warn"><a class="back" href="#/machines/${n}">Back to ${n}</a>
    <h1 tabindex="-1">Apple's licence may not allow macOS jobs for other people</h1>
    <p class="lede">Apple licence warning, version 1. It covers macOS jobs only. Linux jobs on this Mac are not affected.</p>
    <p style="margin-top:20px">The macOS 26 licence, section 2I, says that unless Apple permits it you agree:</p>
    <blockquote class="quote">not to use the Apple Software, or any of its functionality, in connection with service bureau, time-sharing, terminal sharing or other similar types of services, whether such services are being provided within your own organization or to third parties.</blockquote>
    <p><a href="#" data-out="www.apple.com/legal/sla/docs/macOSTahoe.pdf">Read the whole licence on apple.com</a></p>
    <ul class="terms">
      <li><h2>good-runner can't tell you this is allowed</h2><p>The licence is between you and Apple. If you turn macOS jobs on, the decision and the consequences are yours.</p></li>
      <li><h2>Two at a time</h2><p>The same licence allows up to two extra copies of macOS in VMs on a Mac, for listed purposes that include software development and testing. good-runner never starts more than two.</p></li>
    </ul>
    <div class="sign"><h2>Which repos may send macOS jobs?</h2>
      ${S.order.map((r) => `<label class="tick"><input type="checkbox" class="macrepo" value="${r}" data-gate="go"><span>${T(r)}${REPOS[r].queue["macos-arm64"] ? `<br>${plural(REPOS[r].queue["macos-arm64"], "macOS job")} queued now` : ""}</span></label>`).join("") || "<p>Pick a repo first. Your list is empty.</p>"}
      <label class="tick" style="border-top:2px solid"><input type="checkbox" data-gate="go" data-must><span>I have read Apple's licence and I accept responsibility for running macOS jobs on this Mac.</span></label>
      <div class="row"><button type="button" class="btn stop solid" id="go" disabled data-act="macon" data-v="${n}">Turn on macOS jobs</button><a class="link" href="#/machines/${n}">Keep them off</a></div></div></div>`;
}

/* 8. Activity --------------------------------------------------------- */
const REASON = { no_job: "No job arrived", stopped: "Stopped when the key was frozen", machine_lost: "Machine went away" };
const RESULT = { success: "Passed on GitHub", failure: "Failed on GitHub", cancelled: "Cancelled on GitHub" };
function activity() {
  const names = Object.keys(S.machines);
  if (!S.runs.length) return `<h1 tabindex="-1">No jobs yet</h1><div class="empty"><div><p class="lede">Every job your machines run is listed here, with a link to it on GitHub.</p><div class="row">${names.length ? "" : `<a class="btn" href="#/machines/add">Add a machine</a>`}<a class="btn plain" href="#/repos">My repos</a></div></div>${pic({ photo: "desk", hw: "A computer switched off under a desk" }, false)}</div>`;
  const total = {};
  S.runs.forEach((r) => (total[r.machine] = (total[r.machine] || 0) + r.dur));
  const lanes = names.filter((n) => total[n] || S.machines[n].running.length || S.machines[n].offline).map((n) => {
    const m = S.machines[n];
    const bars = S.runs.filter((r) => r.machine === n).map((r) => `<button type="button" class="${r.reason === "no_job" ? "none" : ""}" style="left:${(r.at / 24) * 100}%;width:${(r.dur / 24) * 100}%" data-act="run" data-v="${r.id}" data-f="run${r.id}" aria-pressed="${S.run === r.id}" aria-label="${r.repo}, ended ${r.end}"></button>`).join("");
    const now = !S.suspended && live(m) && m.running.length ? `<button type="button" class="live" style="width:${Math.max(...m.running.map((j) => j.mins)) / 14.4 + 0.6}%" data-act="go" data-v="#/machines/${n}" aria-label="${plural(m.running.length, "job")} running now"></button>` : "";
    const gone = m.offline ? `<div class="gone" style="left:0"></div>` : m.state === "frozen" ? `<div class="gone froze" style="left:${(22.23 / 24) * 100}%"></div>` : "";
    const hrs = (total[n] || 0) + m.running.reduce((a, j) => a + j.mins / 60, 0);
    return `<div class="lane"><a class="typed" href="#/machines/${n}">${n}</a><div class="bar">${gone}${bars}${now}</div><span>${m.offline ? "offline" : hrs.toFixed(1) + " h"}</span></div>`;
  }).join("");
  const running = S.suspended ? [] : names.flatMap((n) => S.machines[n].running.map((j) => ({ ...j, n })));
  return `<h1 tabindex="-1">What your machines did</h1>
    <p class="lede">The last 24 hours. A result from a donated machine is not release evidence, so projects should rerun anything they ship.</p>
    <div class="lanes">${lanes}<div class="ticks"><span></span><div><span>14:30</span><span>20:30</span><span>02:30</span><span>08:30</span><span>now</span></div><span></span></div></div>
    <ul class="runs">${running.map((j) => `<li><div><strong>Now</strong></div><div>${T(j.repo)}<br>${j.job}</div><div>${j.n}, ${j.mins} minutes so far</div><div><strong>Running</strong><br><a href="#" data-out="github.com/${j.repo}/actions/runs/${j.run}">Run ${j.run}</a></div></li>`).join("")}
    ${S.runs.map((r) => `<li id="r${r.id}" class="${S.run === r.id ? "on" : ""}"><div class="typed">${r.end}</div><div>${T(r.repo)}<br>${r.job}${S.run === r.id ? `<br><button type="button" class="link" data-act="block" data-v="${r.repo}">${S.blocked.includes(r.repo) ? "Blocked" : "Block this repo"}</button> &nbsp; <button type="button" class="link" data-act="report" data-v="${r.repo}">Report it</button>` : ""}</div><div>${r.machine}, ${plural(Math.max(1, Math.round(r.dur * 60)), "minute")}</div><div>${r.reason === "completed" ? RESULT[r.result] : REASON[r.reason]}<br>${r.reason === "no_job" ? "" : `<a href="#" data-out="github.com/${r.repo}/actions/runs/${r.run}">Run ${r.run}</a> &nbsp; `}<button type="button" class="link" data-act="run" data-v="${r.id}" data-f="m${r.id}" aria-expanded="${S.run === r.id}">${S.run === r.id ? "Close" : "Block or report"}</button></div></li>`).join("")}</ul>`;
}

/* 9. Maintainer setup --------------------------------------------------- */
const picker = (repo, page) => `<label class="field pick">Repo<select data-pick="${page}" data-f="pick">${Object.entries(S.mine).map(([r, d]) => `<option value="${r}" ${r === repo ? "selected" : ""}>${r}${d.private ? " (private)" : ""}</option>`).join("")}</select></label>`;
function setup(repo) {
  const d = S.mine[repo]; if (!d) return missing();
  const label = `good-runner/${S.label}/\${{ github.run_id }}`;
  const head = `<h1 tabindex="-1">Get donated machines for a repo</h1>${picker(repo, "setup")}`;
  if (d.suspended) return `${head}<section class="halt" style="margin:30px 0 0;padding-left:26px"><h2>This repo is suspended</h2><p>A donor reported it on 18 Dec 2026 for jobs that mined coins. No donated machine takes its jobs. Jobs that ask for a good-runner label stay queued on GitHub until they time out.</p><button type="button" class="btn" data-act="appeal">Write to the maintainer of good-runner</button></section>`;
  const okd = S.donors[repo].approved.length;
  return `${head}
    <section class="panel"><h2>1. Install the GitHub App</h2><div>
      ${d.installed ? `<p><strong>${T("goodrunner-app")} is installed on this repo.</strong></p>` : `<p><strong>${T("goodrunner-app")} is not installed on this repo.</strong></p>`}
      <p>It asks for the ${T("Administration: write")} permission, because GitHub requires that to register a runner. The same permission can delete the repo, edit branch protection and manage collaborators. good-runner keeps the App's key in Google Cloud KMS and uses it only to register and remove runners.</p>
      ${d.installed ? "" : `<button type="button" class="btn" data-act="install" data-v="${repo}">Install on GitHub</button>`}</div></section>
    ${d.installed ? `<section class="panel"><h2>2. Copy the label</h2><div>
      <div class="labels"><label class="field">Machine<select data-act="label" data-f="label">${Object.entries(OS_NAMES).map(([k, v]) => `<option value="${k}" ${k === S.label ? "selected" : ""}>${v}</option>`).join("")}</select></label>
        <label class="field">Label<textarea id="label" readonly rows="1" spellcheck="false">${esc(label)}</textarea></label><button type="button" class="btn" data-act="copylabel" data-f="copy">Copy</button></div>
      <div class="yaml" tabindex="0" aria-label="Workflow example">jobs:
  test:
    runs-on: <mark>${label}</mark>
    steps:
      - uses: actions/checkout@v5
      - run: make test</div>
      <p>The run id has to be there. It ties the runner to one run, so a donated machine can't be handed a different one.</p>
      ${repo === "tidewatch/station" ? `<p class="err">${T("firmware.yml")} line 14 asks for ${T("good-runner/linux-x64")} with no run id. good-runner ignores that job.</p>` : ""}</div></section>
    <section class="panel"><h2>3. Choose who may help</h2><div>${d.private ? `
      <p><strong>Only donors you approve by name.</strong> Public help isn't available for private repos.</p>
      <p>A donor can read this repo's code and secrets. good-runner uses iyi's own TLS, which has not been independently audited. Signing keys do not belong on donated hardware.</p>
      <label class="field" style="max-width:460px;margin-top:18px">Invite a donor by GitHub login<input type="text" id="login" data-f="login" autocomplete="off" spellcheck="false"></label>
      <div class="row"><button type="button" class="btn" data-act="invite" data-v="${repo}">Send invitation</button><a href="#/donors/${repo}">See donors</a></div>
      ${S.donors[repo].invited.length ? `<p>Invited, no answer yet: ${list(S.donors[repo].invited.map(T))}</p>` : ""}`
      : d.publicHelp ? `<div class="stamp"><span>Public help is on</span><span>Accepted by ${T(d.publicHelp.by)}</span><span>${d.publicHelp.at}, notice version ${d.publicHelp.version}</span></div>
      <p style="margin-top:20px">Every job that asks for a good-runner label may go to any donor who chose this repo.</p>
      <div style="max-width:300px;margin-top:18px"><strong>Jobs at once on donors you haven't approved</strong><div class="step"><button type="button" data-act="maxjobs" data-v="${repo}|-5" data-f="mj-" aria-label="Fewer jobs">${icon.less}</button><output>${d.maxJobs}</output><button type="button" data-act="maxjobs" data-v="${repo}|5" data-f="mj+" aria-label="More jobs">${icon.more}</button></div></div>
      <div class="row" style="margin-top:20px"><button type="button" class="btn stop" data-act="helpoff" data-v="${repo}">Turn off public help</button><span>No new jobs go out. Jobs already running finish.</span></div>`
      : `<p><strong>Right now, only donors you approve.</strong> ${okd ? `You have approved ${plural(okd, "machine")}.` : "You haven't approved any."} <a href="#/donors/${repo}">See donors</a></p>
      <p>You can also take help from any donor who picks this repo. More machines, but strangers run your jobs.</p>
      <a class="btn plain" href="#/setup/${repo}/public-help">Read the public help notice</a>`}</div></section>` : `<p style="margin-top:34px"><strong>The label and the choice of who may help appear once the App is installed.</strong></p>`}`;
}
function publicHelp(repo) {
  const d = S.mine[repo]; if (!d || d.private) return missing();
  return `<div class="notice"><a class="back" href="#/setup/${repo}">Back to setup</a>
    <h1 tabindex="-1">Public help means strangers run your jobs</h1>
    <p class="lede">Public help notice, version 1, for ${T(repo)}.</p>
    <ul class="terms">
      <li><h2>They can read your secrets</h2><p>The machine's owner can read the code, the job's ${T("GITHUB_TOKEN")} and every secret the job is given.</p></li>
      <li><h2>They can fake a result</h2><p>A green check from a donated machine is not release evidence. good-runner can't detect a faked one. Rerun on a runner you trust before you ship.</p></li>
      <li><h2>They can poison caches</h2><p>A cache saved by a donated job can be restored later by your release job.</p></li>
      <li><h2>There is no check per job</h2><p>Every job in this repo that asks for a good-runner label may go to any donor who chose the repo.</p></li>
      <li><h2>There are no guarantees</h2><p>good-runner sandboxes jobs as well as it can. There are no guarantees, for the project or for the donor.</p></li>
    </ul>
    <div class="sign">
      <label class="tick"><input type="checkbox" data-gate="go" data-must><span>I understand that any donor can read what these jobs can read, including secrets.</span></label>
      <label class="tick"><input type="checkbox" data-gate="go" data-must><span>I won't treat a donated result as release evidence.</span></label>
      <label class="tick"><input type="checkbox" data-gate="go" data-must><span>I accept this risk for ${T(repo)}.</span></label>
      <div class="row"><button type="button" class="btn" id="go" disabled data-act="helpon" data-v="${repo}">Accept and turn on public help</button><a class="link" href="#/setup/${repo}">Leave it off</a></div>
      <p style="margin-top:16px">Your login, the date and the notice version are recorded. You can turn it off at any time.</p></div></div>`;
}

/* 10. Donor approvals --------------------------------------------------- */
function donors(repo) {
  const d = S.mine[repo], x = S.donors[repo]; if (!d) return missing();
  return `<h1 tabindex="-1">Donors for ${T(repo.replace("/", "/<wbr>"))}</h1>${picker(repo, "donors")}
    <section class="sec" style="margin-top:36px"><h2>${x.pending.length ? `${plural(x.pending.length, "machine")} waiting for your answer` : "Nobody is waiting for an answer"}</h2>
    ${x.pending.length ? `<p>You approve a machine, not a person. The same donor asks again for each one.</p><ul class="asks">${x.pending.map((p, i) => `<li><div><h3>${T(p.who)}</h3>
        <p class="warnline red">This person can read your code and secrets.</p>
        ${d.private ? `<p style="margin-top:8px">This repo is private. good-runner uses iyi's own TLS, which has not been independently audited. Signing keys do not belong on donated hardware.</p>` : ""}
        ${p.isolation === "host" ? `<p style="margin-top:8px">This machine runs jobs on bare metal, with no VM. What one job leaves behind, the next one can read.</p>` : ""}
        <div class="row" style="margin-top:16px"><button type="button" class="btn" data-act="approve" data-v="${repo}|${i}">Approve ${p.machine}</button><button type="button" class="btn plain" data-act="refuse" data-v="${repo}|${i}">Refuse</button></div></div>
      <dl class="facts"><dt>Machine</dt><dd>${T(p.machine)}</dd><dt>Runs</dt><dd>${OS_NAMES[p.platform]}, ${p.hw}</dd><dt>Isolation</dt><dd>${p.isolation === "vm" ? "Throwaway VM per job" : "Bare metal, no VM"}</dd><dt>Fingerprint</dt><dd>${T(p.fp)}</dd><dt>Asked</dt><dd>${p.asked}</dd></dl></li>`).join("")}</ul>` : `<p>${d.private ? "Donors have to be invited to a private repo by name before they can ask." : d.publicHelp ? "Public help is on, so donors don't need your approval. Approving a machine raises its time limit from 60 to 360 minutes." : "Requests appear here when a donor asks to help."} <a href="#/setup/${repo}">Repo setup</a></p>`}</section>
    <section class="sec"><h2>Approved machines</h2>${x.approved.length ? `<table class="given"><thead><tr><th>Donor</th><th>Machine</th><th>Fingerprint</th><th>Approved</th><th></th></tr></thead><tbody>${x.approved.map((a, i) => `<tr><td>${T(a.who)}</td><td>${T(a.machine)}<br>${OS_NAMES[a.platform]}, ${a.isolation === "vm" ? "VM" : "bare metal"}</td><td>${T(a.fp)}</td><td>${a.frozen ? `<strong class="red">Frozen: its key was copied</strong><br>It gets no jobs. Change any secret it could have read.` : `${a.since}, by ${a.by}`}</td><td><button type="button" class="btn stop" data-act="unapprove" data-v="${repo}|${i}">Revoke</button></td></tr>`).join("")}</tbody></table>` : `<p>You haven't approved any machine for this repo.</p>`}</section>`;
}
const curl = (h) => h.replace(/(\w)'(\w)/g, "$1\u2019$2");
const missing = () => `<h1 tabindex="-1">That page isn't here</h1><p class="lede"><a href="#/repos">Go to my repos</a></p>`;

/* Routing -------------------------------------------------------------- */
let side = "", lastRoute = "";
function render() {
  const route = location.hash || "#/";
  const p = route.slice(2).split("/");
  const firstMine = Object.keys(S.mine)[0];
  const repoAt = (i) => (p[i] && p[i + 1] ? `${p[i]}/${p[i + 1]}` : firstMine);
  let to = "donor", html;
  if (route === "#/") html = landing();
  else {
    let b;
    if (p[0] === "repos") b = repos();
    else if (p[0] === "find") b = find();
    else if (p[0] === "notice") b = donorNotice(repoAt(1));
    else if (p[0] === "machines") b = !p[1] ? machines() : p[1] === "add" ? addMachine() : p[2] === "bare-metal" ? bareMetal(p[1]) : p[2] === "macos-jobs" ? appleNotice(p[1]) : machine(p[1]);
    else if (p[0] === "activity") b = activity();
    else if (p[0] === "setup") { to = "maint"; b = p[3] === "public-help" ? publicHelp(repoAt(1)) : setup(repoAt(1)); }
    else if (p[0] === "donors") { to = "maint"; b = donors(repoAt(1)); }
    else b = missing();
    html = frame(to, route, b);
  }
  const moved = route !== lastRoute;
  const keep = !moved && document.activeElement && document.activeElement.dataset ? document.activeElement.dataset.f : null;
  document.body.className = to + (side && side !== to ? " swap" : "");
  $("#app").innerHTML = curl(html);
  side = to; lastRoute = route;
  if (moved) { scrollTo(0, 0); const h = $("h1"); if (h && S.started) h.focus({ preventScroll: true }); }
  else if (keep) { const el = $(`[data-f="${CSS.escape(keep)}"]`); if (el && !el.disabled) el.focus({ preventScroll: true }); else if (el) { const alt = $$("button:not([disabled])", el.parentNode)[0]; if (alt) alt.focus({ preventScroll: true }); } }
  S.started = true;
}
const go = (h) => { if (location.hash === h) render(); else location.hash = h; };
addEventListener("hashchange", render);

let toastT;
function toast(t) { let el = $(".toast"); if (!el) { el = document.createElement("div"); el.className = "toast"; el.setAttribute("role", "status"); document.body.append(el); } el.textContent = t; clearTimeout(toastT); toastT = setTimeout(() => el.remove(), 4200); }
function ask({ title, body, yes, danger, need, done }) {
  const d = $("#ask");
  d.innerHTML = curl(`<h2>${title}</h2>${body}${need ? `<label class="tick"><input type="checkbox" data-gate="askyes" data-must><span>${need}</span></label>` : ""}<div class="row">${yes ? `<button type="button" class="btn ${danger ? "stop solid" : ""}" id="askyes" ${need ? "disabled" : ""}>${yes}</button>` : ""}<button type="button" class="link" id="askno">${yes ? "Cancel" : "Close"}</button></div>`);
  $("#askno").onclick = () => d.close();
  if (yes) $("#askyes").onclick = () => { d.close(); done(); };
  d.showModal();
}

/* Actions -------------------------------------------------------------- */
const swap = (i, j) => { [S.order[i], S.order[j]] = [S.order[j], S.order[i]]; render(); toast(`${S.order[j]} is now number ${j + 1}`); };
const ACT = {
  signin() { S.signedIn = true; go("#/repos"); },
  signout() { S.signedIn = false; go("#/"); },
  go(v) { go(v); },
  up(v) { swap(+v, +v - 1); },
  down(v) { swap(+v, +v + 1); },
  leave(v) { ask({ title: `Stop helping ${v}?`, body: `<p>Your machines take no more of its jobs. Any job already running finishes.</p>`, yes: "Stop helping", done() { S.order = S.order.filter((r) => r !== v); render(); } }); },
  commit(v) { if (S.noticeAt) { S.order.push(v); render(); toast(`${v} is number ${S.order.length} on your list`); } else go("#/notice/" + v); },
  ask(v) { ask({ title: `Ask to help ${v}?`, body: `<p>The maintainer sees your GitHub login and, for each machine, its name, size and key fingerprint. They are told you can read the repo's code and secrets.</p>`, yes: "Ask to help", done() { S.asked.push(v); render(); } }); },
  acceptdonor(v) { S.noticeAt = TODAY; if (!S.order.includes(v)) S.order.push(v); S.invites = S.invites.filter((r) => r !== v); if (REPOS[v].private) S.ok[v] = {}; go("#/repos"); toast(`${v} is number ${S.order.length} on your list`); },
  onlymine(v, el) { S.onlyMine = el.checked; $("#found").innerHTML = results(); },
  code() {
    const v = $("#code").value.toUpperCase().replace(/[^A-Z0-9]/g, "");
    if (v === ENROL.code && !S.machines[ENROL.name]) { S.enrol = "match"; S.enrolErr = ""; render(); scrollTo(0, 0); $("h1").focus({ preventScroll: true }); return; }
    S.enrolErr = v.length < 8 ? "The code has eight letters and numbers." : S.machines[ENROL.name] && v === ENROL.code ? "That code has been used. Run good-runner enrol again for a new one." : "No machine is waiting with that code. Check it, or run good-runner enrol again if it's older than 10 minutes.";
    $("#codeerr").textContent = S.enrolErr; $("#code").focus();
  },
  enrolyes() {
    const e = ENROL;
    S.machines[e.name] = { photo: "mini", hw: e.hw, os: e.os, platform: e.platform, cpus: e.cpus, mem: e.mem, disk: e.disk, offers: ["linux-x64"], isolation: "vm", driver: "Firecracker", state: "active", seen: "now", slots: 1, useCpus: 6, useMem: 16, useDisk: 80, fp: e.fp, running: [], hours: "all" };
    S.enrol = "done"; render(); scrollTo(0, 0);
  },
  enrolno() { S.enrol = "code"; S.enrolErr = "Refused. That machine was not added and its code no longer works."; render(); },
  step(v) { const [n, k, by, min, max] = v.split("|"); const m = S.machines[n]; m[k] = Math.min(+max, Math.max(+min, m[k] + +by)); if (k === "slots" && m.slots < m.running.length) toast("Jobs already running will finish first"); render(); },
  hour(v) { const [n, h] = v.split("|"); const m = S.machines[n]; const s = new Set(hoursOf(m)); s.has(+h) ? s.delete(+h) : s.add(+h); m.set = [...s].sort((a, b) => a - b); render(); },
  preset(v) { const [n, k] = v.split("|"); S.machines[n].hours = k; delete S.machines[n].set; render(); },
  drain(v) { S.machines[v].draining = true; render(); toast(`${v} takes no more jobs`); },
  pause(v) { const m = S.machines[v]; const stop = () => { m.paused = true; m.running = []; render(); }; m.running.length ? ask({ title: `Pause ${v} now?`, body: `<p>${m.running.length === 1 ? "The job it's running stops" : `The ${m.running.length} jobs it's running stop`}, and the maintainers have to rerun. Drain instead if you can wait for them to finish.</p>`, yes: "Pause now", danger: true, done: stop }) : stop(); },
  resume(v) { const m = S.machines[v]; m.paused = m.draining = m.noshow = false; render(); toast(`${v} is taking jobs again`); },
  revoke(v) { ask({ title: `Revoke ${v}?`, body: `<p>Its key stops working for good and any job it's running stops. Maintainers who approved it have to approve the new key if you add it again.</p>`, yes: "Revoke", danger: true, done() { delete S.machines[v]; go("#/machines"); toast(`${v} is revoked`); } }); },
  hoston(v) { const m = S.machines[v]; m.isolation = "host"; m.wasOffers = m.offers; m.offers = [m.platform]; go("#/machines/" + v); toast(`${v} runs jobs on bare metal`); },
  hostoff(v) { const m = S.machines[v]; m.offers = m.wasOffers || []; m.isolation = m.driver ? "vm" : "none"; render(); },
  macon(v) { const m = S.machines[v]; m.macos = $$(".macrepo:checked").map((e) => e.value); m.offers = ["linux-arm64", "macos-arm64"]; go("#/machines/" + v); },
  macoff(v) { const m = S.machines[v]; m.macos = false; m.offers = ["linux-arm64"]; render(); },
  run(v) { S.run = S.run === +v ? null : +v; render(); const el = $("#r" + v); if (S.run && el) { const b = el.getBoundingClientRect(); if (b.top < 0 || b.bottom > innerHeight) el.scrollIntoView({ block: "center" }); } },
  block(v) { if (S.blocked.includes(v)) return; ask({ title: `Block ${v}?`, body: `<p>It comes off your list and none of your machines takes its jobs again. The project isn't told.</p>`, yes: "Block this repo", danger: true, done() { S.blocked.push(v); S.order = S.order.filter((r) => r !== v); render(); toast(`${v} is blocked`); } }); },
  report(v) { ask({ title: `Report ${v}`, body: `<p>The report and the run link go to the maintainer of good-runner, who can suspend the repo.</p><label class="field">What did the job do?<input type="text" autocomplete="off"></label>`, yes: "Send report", done() { toast("Report sent"); } }); },
  appeal() { ask({ title: "Write to the maintainer of good-runner", body: `<p>Abuse reports and suspensions are read by a person.</p><label class="field">Message<input type="text" autocomplete="off"></label>`, yes: "Send", done() { toast("Message sent"); } }); },
  install(v) { ask({ title: "GitHub asks you to install goodrunner-app", body: `<p>On GitHub you choose the repo and see the permission it asks for, ${T("Administration: write")}. GitHub then sends you back here.</p>`, yes: "Install", done() { S.mine[v].installed = true; render(); } }); },
  label(v, el) { S.label = el.value; render(); },
  copylabel() { const i = $("#label"); i.focus(); i.select(); const fall = () => { let ok = false; try { ok = document.execCommand("copy"); } catch {} toast(ok ? "Label copied" : "Label selected. Copy it with your keyboard."); }; try { navigator.clipboard.writeText(i.value).then(() => toast("Label copied"), fall); } catch { fall(); } },
  invite(v) { const l = $("#login").value.trim().replace(/^@/, ""); if (!/^[a-z\d](?:[a-z\d-]{0,38})$/i.test(l)) { toast("Type a GitHub login"); $("#login").focus(); return; } S.donors[v].invited.push(esc(l)); render(); toast(`${l} is invited`); },
  helpon(v) { S.mine[v].publicHelp = { by: ME, at: TODAY, version: 1 }; go("#/setup/" + v); },
  helpoff(v) { ask({ title: "Turn off public help?", body: `<p>Only machines you approved get new jobs. Jobs already running finish. Donors keep whatever they have already read.</p>`, yes: "Turn off public help", danger: true, done() { S.mine[v].publicHelp = null; render(); } }); },
  maxjobs(v) { const [r, by] = v.split("|"); S.mine[r].maxJobs = Math.min(100, Math.max(5, S.mine[r].maxJobs + +by)); render(); },
  approve(v) { const [r, i] = v.split("|"); const p = S.donors[r].pending[i], priv = S.mine[r].private; ask({ title: `Approve ${p.machine}?`, body: `<p>${T(p.who)} will be able to read the code of ${T(r)} and every secret its jobs are given.${priv ? " iyi's TLS has not been independently audited." : ""} There are no guarantees.</p><p>Fingerprint ${T(p.fp)}</p>`, need: priv ? `I trust ${p.who} with this repo's code and secrets, and no signing keys reach these jobs.` : `I trust ${p.who} with this repo's code and secrets.`, yes: "Approve", done() { S.donors[r].pending.splice(i, 1); S.donors[r].approved.push({ ...p, since: TODAY, by: ME }); render(); toast(`${p.machine} is approved`); } }); },
  refuse(v) { const [r, i] = v.split("|"); const p = S.donors[r].pending.splice(i, 1)[0]; render(); toast(`${p.machine} is refused`); },
  unapprove(v) { const [r, i] = v.split("|"); const a = S.donors[r].approved[i]; ask({ title: `Revoke ${a.machine}?`, body: `<p>It gets no more jobs from ${T(r)}. ${T(a.who)} may still have anything it already read, so change the secrets it saw.</p>`, yes: "Revoke", danger: true, done() { S.donors[r].approved.splice(i, 1); render(); } }); },
  guide() { $("#guide").showModal(); },
  closeguide() { $("#guide").close(); },
};

/* Everything is delegated from the document, because a published copy runs in a sandbox that blocks links and forms. */
document.addEventListener("click", (e) => {
  const out = e.target.closest("[data-out]");
  if (out) { e.preventDefault(); ask({ title: "This opens another site", body: `<p>In the product this link goes to:</p><p class="typed" style="overflow-wrap:anywhere">${out.dataset.out}</p>` }); return; }
  const b = e.target.closest("[data-act]");
  if (b && b.tagName !== "SELECT" && b.type !== "checkbox") { e.preventDefault(); if (!b.disabled) ACT[b.dataset.act](b.dataset.v, b); return; }
  const g = e.target.closest("[data-guide]");
  if (g) { $("#guide").close(); GUIDE[+g.dataset.guide][1](); return; }
  const a = e.target.closest('a[href^="#/"]');
  if (a) { e.preventDefault(); if (a.getAttribute("href") === "#/machines/add") { S.enrol = "code"; S.enrolErr = ""; } go(a.getAttribute("href")); }
}, true);
function gates(id) {
  const btn = document.getElementById(id), all = $$(`[data-gate="${id}"]`), must = all.filter((x) => x.hasAttribute("data-must")), any = all.filter((x) => !x.hasAttribute("data-must"));
  btn.disabled = !(must.every((x) => x.checked) && (!any.length || any.some((x) => x.checked)));
}
document.addEventListener("change", (e) => {
  const t = e.target;
  if (t.dataset.pick) go(`#/${t.dataset.pick}/${t.value}`);
  else if (t.dataset.gate) gates(t.dataset.gate);
  else if (t.dataset.act) ACT[t.dataset.act](t.dataset.v, t);
});
document.addEventListener("input", (e) => {
  const t = e.target;
  if (t.id === "q") { S.query = t.value; $("#found").innerHTML = results(); }
  if (t.dataset.match) document.getElementById(t.dataset.gateFor).disabled = t.value.trim() !== t.dataset.match;
  if (t.id === "code") { const v = t.value.toUpperCase().replace(/[^A-Z0-9]/g, "").slice(0, 8); t.value = v.length > 4 ? v.slice(0, 4) + "-" + v.slice(4) : v; }
});
document.addEventListener("keydown", (e) => {
  if (e.key === "Enter" && e.target.id === "code") ACT.code();
  if (e.key === "Enter" && e.target.id === "login") ACT.invite(e.target.closest("div").parentNode.querySelector('[data-act="invite"]').dataset.v);
  const g = e.target.closest && e.target.closest(".grip");
  if (g && (e.key === "ArrowUp" || e.key === "ArrowDown")) {
    e.preventDefault();
    const i = S.order.indexOf(g.closest("li").dataset.repo), j = i + (e.key === "ArrowUp" ? -1 : 1);
    if (j >= 0 && j < S.order.length) swap(i, j);
  }
});

/* Dragging a repo up or down the list */
document.addEventListener("pointerdown", (e) => {
  const grip = e.target.closest(".grip"); if (!grip || e.button) return;
  e.preventDefault();
  const li = grip.closest("li"), ol = li.parentNode; let from = e.clientY, y = from, moved = false, frame = 0;
  grip.setPointerCapture(e.pointerId); li.classList.add("drag");
  const place = () => {
    if (Math.abs(y - from) > 3) moved = true;
    // Only the neighbours move in the document: detaching the dragged row would drop its pointer capture.
    for (let prev; (prev = li.previousElementSibling) && from - y > prev.offsetHeight / 2;) { from -= prev.offsetHeight; ol.insertBefore(prev, li.nextElementSibling); }
    for (let nxt; (nxt = li.nextElementSibling) && y - from > nxt.offsetHeight / 2;) { from += nxt.offsetHeight; ol.insertBefore(nxt, li); }
    const low = li.previousElementSibling ? -Infinity : -12, high = li.nextElementSibling ? Infinity : 12;
    li.style.transform = `translateY(${Math.min(high, Math.max(low, y - from))}px)`;
    $$("li", ol).forEach((x, i) => { const n = $(".n", x); if (n) n.textContent = i + 1; });
  };
  const move = (ev) => { y = ev.clientY; place(); };
  const edge = () => { // the page follows when the finger nears the top or bottom
    const by = y < 90 ? -9 : y > innerHeight - 90 ? 9 : 0;
    if (by && moved) { const was = scrollY; scrollBy(0, by); from -= scrollY - was; place(); }
    frame = requestAnimationFrame(edge);
  };
  frame = requestAnimationFrame(edge);
  const up = () => {
    cancelAnimationFrame(frame);
    grip.removeEventListener("pointermove", move); grip.removeEventListener("pointerup", up); grip.removeEventListener("pointercancel", up);
    S.order = $$("li", ol).map((x) => x.dataset.repo); render();
    if (moved) toast(`${li.dataset.repo} is now number ${S.order.indexOf(li.dataset.repo) + 1}`);
  };
  grip.addEventListener("pointermove", move); grip.addEventListener("pointerup", up); grip.addEventListener("pointercancel", up);
});

/* Reviewer's list ------------------------------------------------------- */
const at = (h, f) => () => { fresh(); S.started = true; if (f) f(); lastRoute = ""; go(h); };
const nobody = () => { S.order = []; S.machines = {}; S.runs = []; S.invites = []; S.noticeAt = ""; };
const GUIDE = [
  ["1. Landing and sign-in", at("#/")],
  ["2. Find repos, and private invitations", at("#/find")],
  ["2. Donor notice before a first commitment", at("#/notice/seedbank/catalogue", () => { nobody(); })],
  ["2. Donor notice for a private repo", at("#/notice/eastgate/intake")],
  ["3. My ranked repos", at("#/repos")],
  ["4. Add a machine: the code", at("#/machines/add")],
  ["4. Add a machine: the fingerprint", at("#/machines/add", () => { S.enrol = "match"; })],
  ["5. Machines", at("#/machines")],
  ["5. Machine: working", at("#/machines/garage-tower")],
  ["5. Machine: frozen", at("#/machines/coat-closet")],
  ["5. Machine: paused after three no-shows", at("#/machines/garage-tower", () => { const m = S.machines["garage-tower"]; m.paused = m.noshow = true; m.running = []; })],
  ["6. Bare-metal warning", at("#/machines/hall-laptop/bare-metal")],
  ["7. Apple licence warning", at("#/machines/shelf-mini/macos-jobs")],
  ["8. Activity", at("#/activity")],
  ["9. Maintainer setup: public repo", at("#/setup/tidewatch/station")],
  ["9. Maintainer setup: App not installed", at("#/setup/hollis-tan/paper-maps")],
  ["9. Public help notice", at("#/setup/tidewatch/station/public-help")],
  ["9. Public help turned on", at("#/setup/tidewatch/station", () => { S.mine["tidewatch/station"].publicHelp = { by: ME, at: TODAY, version: 1 }; })],
  ["9. Maintainer setup: private repo", at("#/setup/northpier/ledger-sync")],
  ["10. Donor approvals: public repo", at("#/donors/tidewatch/station")],
  ["10. Donor approvals: private repo", at("#/donors/northpier/ledger-sync")],
  ["11. New account: no repos", at("#/repos", nobody)],
  ["11. New account: no machines", at("#/machines", nobody)],
  ["11. New account: no activity", at("#/activity", nobody)],
  ["11. One machine offline", at("#/machines/desk-pc")],
  ["11. Every machine offline", at("#/repos", () => { Object.values(S.machines).forEach((m) => { m.running = []; if (m.state !== "frozen") { m.offline = true; if (m.seen === "now") m.seen = "11:58"; } }); })],
  ["11. Account suspended", at("#/repos", () => { S.suspended = true; })],
  ["11. Repo suspended", at("#/setup/hollis-tan/scrape-kit")],
];
$("#guide").innerHTML = `<h2>Mock guide</h2><p>Every screen and state in this mock. Each one starts from fresh sample data. This list and its button are not part of the product.</p><ul>${GUIDE.map((g, i) => `<li><button type="button" data-guide="${i}">${g[0]}</button></li>`).join("")}</ul><div class="row"><button type="button" class="link" data-act="closeguide">Close</button></div>`;

const css = document.createElement("style");
css.textContent = `:root{${Object.entries(IMG).filter(([k]) => k !== "hero").map(([k, v]) => `--p-${k}:url("${v}")`).join(";")}}`;
document.head.append(css);
fresh();
render();
