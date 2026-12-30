"use strict";
const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];
const copy = (v) => JSON.parse(JSON.stringify(v));
const plural = (n, one, many = one + "s") => `${n} ${n === 1 ? one : many}`;
const list = (a) => (a.length < 2 ? a.join("") : a.slice(0, -1).join(", ") + " and " + a[a.length - 1]);
const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
const T = (s) => `<span class="typed">${s}</span>`;
const B = (s) => `<b class="typed">${s}</b>`;
const wbr = (r) => r.replace("/", "/<wbr>");
const fp = (s) => `<span class="fp typed">${s.split(" ").map((g) => `<span>${g}</span>`).join("")}</span>`;
const github = (path, words) => `<a href="#" data-out="github.com/${path}">${words}</a>`;
const runLink = (j) => github(`${j.repo}/actions/runs/${j.run}`, "Open on GitHub");
const svg = (d, n = 20) => `<svg width="${n}" height="${n}" viewBox="0 0 20 20" aria-hidden="true"><path d="${d}"/></svg>`;
const icon = {
  up: svg("M4 12l6-6 6 6"), down: svg("M4 8l6 6 6-6"), grip: svg("M3 5h14M3 10h14M3 15h14"),
  less: svg("M4 10h12"), more: svg("M4 10h12M10 4v12"),
  pass: svg("M3 10l5 5 9-10"), fail: svg("M5 5l10 10M15 5L5 15"), stop: svg("M5 5h10v10H5z"), none: svg("M4 10h12"),
};

/* State ------------------------------------------------------------- */
let S = null, back = "";
function fresh(me) {
  S = {
    me, suspended: false, order: ["iyilang/iyi", "brightwater/flood-gauge", "good-runner-ci/good-runner", "kerbline/routes", "old-quarry/members"],
    repos: copy(REPOS), machines: copy(MACHINES), runs: copy(RUNS), mine: copy(MINE), donors: copy(DONORS),
    invites: ["eastgate/intake"], asked: [], blocked: [], noticeAt: "3 Dec 2026", ok: { "old-quarry/members": {} },
    query: "", onlyMine: false, run: null, enrol: "code", enrolErr: "", sys: "linux", added: "", label: "linux-arm64", nextRun: 18274659000,
  };
  if (me === "mara-quill") {
    Object.assign(S, { order: [], machines: {}, runs: [], invites: [], noticeAt: "", ok: {}, donors: {} });
    S.mine = { "mara-quill/paper-maps": { installed: false, publicHelp: null, maxJobs: 20, jobs: [] }, "mara-quill/choir-rota": { private: true, installed: false, publicHelp: null, maxJobs: 20, jobs: [] } };
  }
  if (me === "petra-lund" || me === "t-varga") {
    const names = me === "petra-lund" ? { "shelf-mini": "porch-mini", "garage-tower": "den-tower" } : { "garage-tower": "shed-box" };
    S.machines = Object.fromEntries(Object.entries(names).map(([a, b]) => [b, { ...S.machines[a], running: [] }]));
    S.runs = S.runs.filter((r) => names[r.machine] && r.at < 21).map((r) => ({ ...r, machine: names[r.machine] }));
    Object.assign(S, { order: S.order.slice(0, 4), invites: [], ok: {}, mine: {}, donors: {} });
    if (me === "petra-lund") Object.values(S.machines).forEach((m) => { m.offline = true; m.seen = "11:58"; });
    else S.suspended = true;
  }
  for (const r of Object.keys(S.mine)) S.donors[r] = S.donors[r] || { pending: [], approved: [], invited: [] };
}
const HOURS = { all: [...Array(24).keys()], nights: [0, 1, 2, 3, 4, 5, 6, 19, 20, 21, 22, 23] };
const hoursOf = (m) => m.set || HOURS[m.hours];
const onHours = (m) => hoursOf(m).includes(HOUR);
const live = (m) => !S.suspended && !m.offline && m.state === "active" && !m.paused && !m.draining && m.offers.length > 0 && onHours(m);
const allowed = (repo, name) => S.repos[repo].help === "public" || !!(S.ok[repo] || {})[name];
const queued = (repo) => Object.values(S.repos[repo].queue).reduce((a, b) => a + b, 0);
const waitingOn = (repo) => S.repos[repo].invitedBy || "a maintainer";
const jobsOf = (m) => (S.suspended ? [] : m.running);

// The spec's rule: highest ranked repo first, oldest job first, only systems this machine offers.
function plan() {
  const left = Object.fromEntries(S.order.map((r) => [r, { ...S.repos[r].queue }]));
  const next = {};
  for (const [name, m] of Object.entries(S.machines)) {
    if (!live(m)) continue;
    for (const r of S.order) {
      const os = m.offers.find((o) => left[r][o] > 0 && allowed(r, name) && (o !== "macos-arm64" || (m.macos || []).includes(r)));
      if (os) { left[r][os]--; next[name] = { repo: r, os }; break; }
    }
  }
  return next;
}
// Gives every free slot its next job, the way the coordinator would.
function fill() {
  const took = [];
  for (let again = true; again;) {
    again = false;
    const next = plan();
    for (const [n, m] of Object.entries(S.machines)) {
      if (!next[n] || m.running.length >= m.slots) continue;
      const { repo, os } = next[n], d = S.repos[repo];
      if (!--d.queue[os]) delete d.queue[os];
      m.running.push({ repo, job: d.job[os] || "ci / test", run: String(S.nextRun += 137), mins: 0 });
      took.push([n, repo]); again = true; break;
    }
  }
  return took;
}
function standing(repo, next) {
  const q = S.repos[repo].queue;
  if (S.suspended) return "On hold while your account is suspended";
  if (!queued(repo)) return "No jobs waiting";
  const mine = Object.entries(S.machines).filter(([, m]) => m.offers.some((o) => q[o] > 0));
  if (!mine.length) return Object.keys(S.machines).length ? "None of your machines can run these jobs" : "Waiting for you to add a machine";
  const can = mine.filter(([n]) => allowed(repo, n));
  if (!can.length) return `Waiting for ${T(waitingOn(repo))} to approve ${list(mine.filter(([, m]) => m.state === "active").map(([n]) => T(n)))}`;
  const up = can.filter(([, m]) => live(m));
  if (!up.length) return "Waiting for one of your machines to come back";
  const first = up.filter(([n]) => next[n] && next[n].repo === repo).map(([n]) => T(n));
  if (first.length) return `Next on ${list(first)}`;
  const ahead = [];
  for (const r of S.order) {
    if (r === repo) break;
    if (up.some(([n, m]) => allowed(r, n) && m.offers.some((o) => q[o] > 0 && S.repos[r].queue[o] > 0))) ahead.push(T(r));
  }
  if (ahead.length > 2) return `Waiting behind ${ahead[0]} and ${ahead.length - 1} more`;
  return ahead.length ? `Waiting behind ${list(ahead)}` : "Waiting for a free machine";
}
function stateOf(m) {
  if (S.suspended) return ["Stopped while your account is suspended", "stop"];
  if (m.state === "frozen") return ["Frozen: its key was copied", "stop"];
  if (m.offline) return [`Offline since ${m.seen}`, "off"];
  if (m.noshow) return ["Paused after three no-shows", "ask"];
  if (m.paused) return ["Paused by you", "off"];
  if (m.draining) return [m.running.length ? `Draining, ${plural(m.running.length, "job")} to finish` : "Drained, taking no new jobs", "off"];
  if (!m.offers.length) return ["Can't take jobs yet: no VM support", "off"];
  if (m.running.length) return [`Running ${plural(m.running.length, "job")}`, "run"];
  if (!onHours(m)) return ["Outside its hours", "off"];
  return ["Ready, no job waiting", "idle"];
}
const slots = (m) => `<span class="slots" role="img" aria-label="${jobsOf(m).length} of ${m.slots} slots in use">${[...Array(Math.max(m.slots, jobsOf(m).length))].map((_, i) => `<i class="${i < jobsOf(m).length ? "on" : ""}"></i>`).join("")}</span>`;
const isolation = (m) => (m.isolation === "vm" ? `Throwaway VM per job, ${m.driver}` : m.isolation === "host" ? "Bare metal, no VM" : "None available");
const specs = (m) => `${m.os}, ${m.cpus} CPUs, ${m.mem} GB`;
const words = (q) => Object.entries(q).map(([o, n]) => `${n} ${OS_NAMES[o]}`).join(", ");
// Machines switched on and able to run this repo's jobs, whatever is ahead of it on the list.
const runners = (repo, os) => Object.entries(S.machines).filter(([, m]) => m.state === "active" && !m.offline && !m.paused && !S.suspended && m.offers.some((o) => (os ? o === os : S.repos[repo].queue[o] > 0))).map(([n]) => n);

/* Frame ------------------------------------------------------------- */
const NAV = {
  donor: [["#/repos", "My repos"], ["#/find", "Find repos"], ["#/machines", "Machines"], ["#/activity", "Activity"]],
  maint: [["#/setup", "Your repos"], ["#/donors", "Requests"]],
};
const pendingCount = () => Object.values(S.donors).reduce((n, d) => n + d.pending.length, 0);
function frame(side, route, body) {
  const n = pendingCount();
  const at = /^#\/(repo|notice)\//.test(route) ? (S.order.includes(route.split("/").slice(2, 4).join("/")) ? "#/repos" : "#/find") : route;
  return `<header class="band"><div class="in">
      <a class="mark" href="${side === "donor" ? "#/repos" : "#/setup"}">good-runner</a>
      <nav class="switch" aria-label="Side"><a class="d" href="#/repos" ${side === "donor" ? 'aria-current="true"' : ""}>Donor</a><a class="m" href="#/setup" ${side === "maint" ? 'aria-current="true"' : ""}>Maintainer</a></nav>
      <nav class="nav" aria-label="Pages">${NAV[side].map(([h, t]) => `<a href="${h}" ${at.split("/")[1] === h.slice(2) ? 'aria-current="page"' : ""}>${t}${h === "#/donors" && n ? ` (${n})` : ""}</a>`).join("")}</nav>
      <div class="who">${T(S.me)}<button type="button" class="link" data-act="signout">Sign out</button></div>
    </div></header>
    ${S.suspended ? `<section class="halt" role="alert"><div class="in"><div><h2>Your account is suspended</h2>
      <p>A maintainer reported a machine on this account on 20 Dec 2026. Your machines take no new jobs and the jobs they were running have been stopped. Your ranked list is kept.</p></div>
      <button type="button" class="btn" data-act="appeal">Write to good-runner's maintainer</button></div></section>` : ""}
    <main class="in">${body}</main>
    <footer class="foot"><div class="in"><span>Signed in as ${T(S.me)}</span><button type="button" class="link" data-act="signout">Sign out</button><a href="#" data-act="appeal">Report abuse</a><a href="#" data-out="github.com/good-runner-ci/good-runner">Source on GitHub</a></div></footer>`;
}
const head = (h1, lede = "", extra = "") => `<div class="head"><div><h1 tabindex="-1">${h1}</h1>${lede ? `<p class="lede">${lede}</p>` : ""}</div>${extra}</div>`;
const alerts = (a) => (a.length ? `<ul class="alerts">${a.map((x) => `<li class="${x.stop ? "stop" : x.warn ? "warn" : ""}"><p>${x.html}</p>${x.go}</li>`).join("")}</ul>` : "");

/* 1. Landing and sign-in ---------------------------------------------- */
const DEMO = {
  "brightwater/flood-gauge": ["gauge", "River level alerts for towns downstream of a dam", "A river gauge post standing in high water across from a small town"],
  "kerbline/routes": ["kerb", "Wheelchair routing from surveyed kerb heights", "A person in a wheelchair rolling up a dropped kerb"],
  "seedbank/catalogue": ["seeds", "Catalogue software for community seed libraries", "Hands lifting a jar of beans from a seed library shelf"],
};
let demo = Object.keys(DEMO);
const demoHtml = () => {
  const [pic, about, alt] = DEMO[demo[0]];
  return `<div><ol class="rank">${demo.map((r, i) => `<li><span class="n">${i + 1}</span><div class="body"><h3>${r}</h3><p>${DEMO[r][1]}</p></div>
      <div class="move"><button type="button" data-act="demo" data-v="${i}|-1" data-f="du${r}" aria-label="Move ${r} up" ${i ? "" : "disabled"}>${icon.up}</button><button type="button" data-act="demo" data-v="${i}|1" data-f="dd${r}" aria-label="Move ${r} down" ${i < 2 ? "" : "disabled"}>${icon.down}</button></div></li>`).join("")}</ol>
      <p class="demo-say" role="status">Your machine takes its next job from <mark class="typed next">${demo[0]}</mark>. When that repo has nothing waiting, it moves on to ${T(demo[1])}.</p></div>
    <figure class="ph"><img src="${IMG[pic]}" alt="${alt}"><figcaption>${about}</figcaption></figure>`;
};
function landing() {
  const enter = `<button type="button" class="btn" data-act="signin" data-v="#/repos">Sign in with GitHub</button>`;
  return `<header class="band"><div class="in"><a class="mark" href="#/">good-runner</a><nav class="nav" aria-label="Pages"><a href="#" data-act="jump" data-v="machines">Which machines work</a><a href="#" data-act="jump" data-v="maintainers">For maintainers</a></nav><div class="who"><button type="button" class="link" data-act="signin" data-v="#/repos">Sign in</button></div></div></header>
  <div class="hero"><img src="${IMG.hero}" alt="A small desktop computer sitting idle on a bookshelf between old books, a jar of screws and a lamp">
    <div class="in"><h1 tabindex="-1">Dedicate your idle hardware to the repos you choose</h1>
      <p>good-runner turns a machine you aren't using into a GitHub Actions runner. Each job runs in a throwaway VM that is destroyed when the job ends.</p>
      ${enter}</div></div>
  <section class="in demo"><h2>You put the repos in order</h2><p class="lede">Try it with these three examples.</p><div class="g" id="demo">${demoHtml()}</div></section>
  <section class="in kinds" id="machines"><h2>What do you have?</h2><div class="g">
      <figure class="ph k1"><img src="${IMG.mini}" alt="A small desktop computer on a workbench"><figcaption><h3>A Mac with Apple silicon</h3><p>Runs Linux jobs, each in its own VM. Needs macOS 26 or later. It can run macOS jobs too, once you have read the Apple licence warning.</p></figcaption></figure>
      <figure class="ph k2"><img src="${IMG.tower}" alt="A tower computer in a garage beside a bicycle wheel"><figcaption><h3>A Linux PC</h3><p>Runs Linux jobs, each in its own VM. Needs KVM, which most recent PCs have.</p></figcaption></figure>
      <figure class="ph k3"><img src="${IMG.desk}" alt="A gaming computer under a desk"><figcaption><h3>A Windows PC</h3><p>Runs Linux jobs, each in its own VM. Needs Windows Pro or better; Home is new and untested.</p></figcaption></figure>
      <figure class="ph k4"><img src="${IMG.laptop}" alt="An old laptop on a cardboard box"><figcaption><h3>An old Linux machine without KVM</h3><p>Only without a VM, and only after you accept the bare-metal warning.</p></figcaption></figure>
    </div><p class="cant">Intel Macs can't take part: good-runner doesn't build for them.</p></section>
  <section class="life"><div class="in"><h2>What happens to one job</h2><ol>
      <li>A workflow asks for a good-runner machine by its label.</li>
      <li>An idle machine checks in and gets a job from the highest repo on its owner's list.</li>
      <li>The machine starts a VM with no network card. Connections go through good-runner, which refuses your home network.</li>
      <li>The runner inside the VM runs the steps and sends the logs to GitHub. This site never sees them.</li>
      <li>The VM and its disk are destroyed, and the run is listed on your activity page.</li></ol></div></section>
  <section class="accept"><div class="in"><h2>What you accept as a donor</h2><ul>
      <li>The jobs run code you haven't read.</li><li>They use your internet connection and can see your public IP address.</li><li>good-runner sandboxes jobs as well as it can. There are no guarantees.</li></ul>${enter}</div></section>
  <section class="maints" id="maintainers"><div class="in"><figure class="ph"><img src="${IMG.bench}" alt="A person working at a laptop on a kitchen table beside a rainy window"></figure>
      <div><h2>For maintainers: donated machines for your repo</h2><p>Install the GitHub App, change one line in your workflow and choose who may help.</p>
      <h3>What you accept</h3><ul><li>The machine's owner can read the code, the job's ${T("GITHUB_TOKEN")} and its secrets.</li><li>They can fake results or poison caches.</li><li>good-runner sandboxes jobs as well as it can. There are no guarantees.</li></ul>
      <button type="button" class="btn" data-act="signin" data-v="#/setup">Set up a repo</button></div></div></section>
  <footer class="foot"><div class="in"><a href="#" data-out="github.com/good-runner-ci/good-runner">Source on GitHub, Apache-2.0</a><a href="#" data-act="appeal">Report abuse</a></div></footer>`;
}
function signin() {
  return `<header class="band plainband"><div class="in"><a class="mark" href="#/">good-runner</a></div></header>
  <main class="in signin"><h1 tabindex="-1">Choose a GitHub account</h1><p class="lede">Sample accounts for this mock. Each one opens the product at a different point.</p>
  <ul class="people">${Object.entries(PEOPLE).map(([p, d]) => `<li><button type="button" data-act="be" data-v="${p}"><span><b class="typed">${p}</b><span>${d}</span></span>${svg("M7 4l6 6-6 6")}</button></li>`).join("")}</ul>
  <p class="soft">Sign out at any time to come back here.</p></main>`;
}

/* 3. My repos: the donor's home --------------------------------------- */
function steps(now) {
  const s = [["Pick a repo", "Your machines only ever take jobs from repos you pick.", `<a class="btn" href="#/find">Find a repo</a>`],
    ["Add a machine", "Install good-runner on it and type in the code it shows.", `<a class="btn" href="#/machines/add">Add a machine</a>`],
    ["Watch the first job arrive", "It starts by itself. Nothing else is needed from you.", ""]];
  const n = Object.keys(S.machines)[0], j = n && S.machines[n].running[0];
  if (n) s[1][1] = `${T(n)} is on your account. It runs one job at a time, all day, until you change that.`;
  if (n) s[2] = [j ? "The first job is running" : "The first job is on its way", j ? `${j.job} for ${T(j.repo)}. ${runLink(j)}` : "This usually takes a few seconds.", ""];
  return `<ol class="steps">${s.map(([t, d, go], i) => `<li class="${i < now ? "done" : i === now ? "now" : ""}"><span class="n">${i < now ? icon.pass : i + 1}</span><div><h2>${t}</h2><p>${i === 0 && now > 0 ? `${T(S.order[0])} is number 1 on your list. <a href="#/find">Add another</a>` : d}</p>${i === now ? go : ""}</div></li>`).join("")}</ol>`;
}
function rankRow(r, i, next) {
  const on = Object.entries(S.machines).filter(([, m]) => jobsOf(m).some((j) => j.repo === r)).map(([n]) => `<mark class="typed">${n}</mark>`);
  const q = S.repos[r].queue, odd = Object.entries(q).filter(([o]) => !Object.values(S.machines).some((m) => m.offers.includes(o)));
  return `<li data-repo="${r}"><span class="n" aria-label="Rank ${i + 1}">${i + 1}</span>
    <div class="body"><h3><a href="#/repo/${r}">${wbr(r)}</a></h3>
      ${on.length ? `<p>Running on ${list(on)}</p>` : ""}<p>${standing(r, next)}</p></div>
    <div class="q">${queued(r) ? `<strong>${plural(queued(r), "job")} waiting</strong><span>${words(q)}</span>${odd.length && Object.keys(S.machines).length ? `<span>You have no machine for ${list(odd.map(([o]) => OS_NAMES[o]))}</span>` : ""}` : ""}</div>
    <div class="move">
      <button type="button" data-act="up" data-v="${i}" data-f="up-${r}" aria-label="Move ${r} up" ${i ? "" : "disabled"}>${icon.up}</button>
      <button type="button" data-act="down" data-v="${i}" data-f="down-${r}" aria-label="Move ${r} down" ${i < S.order.length - 1 ? "" : "disabled"}>${icon.down}</button>
      <button type="button" class="grip" data-f="grip-${r}" aria-label="Drag ${r}, or use the arrow keys">${icon.grip}</button></div></li>`;
}
function needs() {
  const a = [];
  for (const [n, m] of Object.entries(S.machines)) {
    if (m.state === "frozen") a.push({ stop: 1, html: `${B(n)} is frozen because its key was copied.`, go: `<a class="btn stop solid" href="#/machines/${n}">See what to do</a>` });
    else if (m.noshow) a.push({ warn: 1, html: `${B(n)} was offered three jobs and started none, so it is paused.`, go: `<a class="btn plain" href="#/machines/${n}">Check it</a>` });
  }
  for (const r of S.invites) a.push({ html: `${B(waitingOn(r))} invited you to help ${T(r)}, a private repo.`, go: `<a class="btn plain" href="#/repo/${r}">Read the invitation</a>` });
  return S.suspended ? [] : a.sort((x, y) => (y.stop || 0) - (x.stop || 0));
}
const spare = `<figure class="ph"><img src="${IMG.laptop}" alt="An old laptop standing unused on a cardboard box"></figure>`;
function repos() {
  const names = Object.keys(S.machines);
  if (!S.order.length) return names.length ? head("Your machines have nothing to do", "They only take jobs from repos on your list, and your list is empty.", `<a class="btn" href="#/find">Find a repo</a>`)
    : `${head("Three steps to your first job")}<div class="start">${steps(0)}${spare}</div>`;
  if (!names.length) return `${head("Now add a machine", `${T(S.order[0])} has ${queued(S.order[0]) ? plural(queued(S.order[0]), "job") + " waiting" : "no jobs waiting right now"}.`)}<div class="start">${steps(1)}${spare}</div>`;
  const next = plan(), jobs = names.flatMap((n) => jobsOf(S.machines[n])), busy = names.filter((n) => jobsOf(S.machines[n]).length);
  const by = {};
  for (const [n, x] of Object.entries(next)) (by[x.repo] = by[x.repo] || []).push(T(n));
  const then = Object.entries(by).map(([r, ns]) => `${list(ns)} ${ns.length > 1 ? "take jobs" : "takes a job"} from ${T(r)}`);
  const up = names.some((n) => live(S.machines[n]));
  const h1 = S.suspended ? "Nothing is running" : jobs.length ? `${plural(jobs.length, "job")} running on ${plural(busy.length, "machine")}` : up ? "Your machines are ready" : names.every((n) => S.machines[n].offline) ? "All your machines are offline" : "None of your machines is taking jobs";
  const lede = S.suspended ? "Your list and machines are kept as they were." : then.length ? `Next: ${list(then)}.` : up ? "Nothing on your list is waiting for them." : names.every((n) => S.machines[n].offline) ? "They pick up jobs again when they are switched on and connected. Nothing is lost." : "Open a machine to see why.";
  return `${head(h1, `<span aria-live="polite">${lede}</span>`)}${alerts(needs())}
    <div class="split"><section><div class="sh"><h2>Your repos, in order</h2><a class="btn plain" href="#/find">Add a repo</a></div>
      <p class="soft">A free machine takes the oldest job it can run from the highest repo.</p>
      <ol class="rank">${S.order.map((r, i) => rankRow(r, i, next)).join("")}</ol></section>
    <aside><div class="sh"><h2>Your machines</h2><a href="#/machines">See all</a></div>
      <ul class="mini">${names.map((n) => { const m = S.machines[n], s = stateOf(m); return `<li class="${s[1]}"><a href="#/machines/${n}"><b class="typed">${n}</b><span>${s[0]}</span></a>${live(m) || jobsOf(m).length ? slots(m) : ""}</li>`; }).join("")}</ul></aside></div>`;
}

/* 2. Find repos and one repo ------------------------------------------- */
function action(r) {
  const d = S.repos[r], rank = S.order.indexOf(r);
  return S.suspended ? "" : S.mine[r] ? `<a class="btn plain" href="#/setup/${r}">You maintain this</a>` : rank >= 0 ? `<span class="onlist">${icon.pass}Number ${rank + 1} on your list</span>`
    : S.blocked.includes(r) ? `<button type="button" class="btn plain" data-act="unblock" data-v="${r}">Unblock</button>`
    : S.asked.includes(r) ? `<span class="onlist">Waiting for the maintainer</span>`
    : S.invites.includes(r) ? `<a class="btn" href="#/notice/${r}">Accept the invitation</a>`
    : d.help === "public" ? `<button type="button" class="btn" data-act="commit" data-v="${r}" data-f="c-${r}">Add to my list</button>`
    : `<button type="button" class="btn plain" data-act="ask" data-v="${r}" data-f="c-${r}">Ask to help</button>`;
}
function demand(r) {
  const d = S.repos[r], can = runners(r), every = Object.keys(d.queue).every((o) => runners(r, o).length);
  if (!queued(r)) return `<strong>No jobs waiting</strong><span>${plural(d.donors, "donor")} already ${d.donors === 1 ? "helps" : "help"}</span>`;
  return `<strong>${plural(queued(r), "job")} waiting, the oldest for ${d.oldest}</strong><span>${can.length ? `${list(can.map(T))} could run ${queued(r) === 1 ? "it" : every ? "these" : "some of these"}` : words(d.queue)}</span><span>${plural(d.donors, "donor")} already ${d.donors === 1 ? "helps" : "help"}${d.help === "public" ? "" : ". The maintainer approves each machine"}</span>`;
}
const foundRow = (r) => `<li><div><h3><a href="#/repo/${r}">${wbr(r)}</a></h3><p>${S.repos[r].about}</p></div><div class="q">${demand(r)}</div><div class="go">${action(r)}</div></li>`;
function results() {
  const q = S.query.trim().toLowerCase();
  const hit = Object.entries(S.repos).filter(([r, d]) => !d.private && !S.blocked.includes(r) && (r + " " + d.about).toLowerCase().includes(q) && (!S.onlyMine || runners(r).length)).map(([r]) => r);
  const fresh = hit.filter((r) => !S.order.includes(r)).sort((a, b) => !!S.mine[a] - !!S.mine[b] || !!runners(b).length - !!runners(a).length || queued(b) - queued(a)), have = S.order.filter((r) => hit.includes(r));
  return `${fresh.length ? `<ul class="found">${fresh.map(foundRow).join("")}</ul>` : `<div class="nothing"><h3>${have.length ? "Every match is already on your list" : `No public repo matches${q ? ` "${esc(S.query)}"` : ""}`}</h3><p>Private repos never appear in search. Ask the maintainer for their donate link, or to invite you by your GitHub login.</p></div>`}
    ${have.length ? `<h2 class="sub">Already on your list</h2><ul class="found">${have.map(foundRow).join("")}</ul>` : ""}`;
}
function find() {
  const any = Object.keys(S.machines).length;
  return `${head("Find a repo to help", any ? "Repos your machines could help right now come first." : "Repos with the most jobs waiting come first.")}
    ${S.invites.length ? alerts(S.invites.map((r) => ({ html: `${B(waitingOn(r))} invited you to help ${T(r)}, a private repo.`, go: `<a class="btn plain" href="#/repo/${r}">Read the invitation</a>` }))) : ""}
    <div class="search"><label class="field">Search public repos<input type="search" id="q" data-f="q" value="${esc(S.query)}" placeholder="Name or what it does"></label>
      ${any ? `<label class="tick"><input type="checkbox" data-act="onlymine" ${S.onlyMine ? "checked" : ""}><span>Only show repos my machines can help now</span></label>` : ""}</div>
    <div id="found">${results()}</div>
    <p class="soft">Private repos are never listed or searchable. You need the maintainer's donate link, or an invitation to ${T(S.me)}.</p>`;
}
function repoPage(r) {
  const d = S.repos[r]; if (!d || (d.private && d.help !== "public" && !S.order.includes(r) && !S.invites.includes(r))) return missing();
  const rank = S.order.indexOf(r), ran = S.runs.filter((x) => x.repo === r), now = Object.entries(S.machines).flatMap(([n, m]) => jobsOf(m).filter((j) => j.repo === r).map((j) => [n, j]));
  return `<a class="back" href="${rank >= 0 ? "#/repos" : "#/find"}">${rank >= 0 ? "Back to my repos" : "Back to find repos"}</a>
    ${head(`${T(wbr(r))}`, `${d.about}. ${d.private ? "Private repo." : github(r, "See it on GitHub")}`, `<div class="acts">${action(r)}</div>`)}
    ${S.invites.includes(r) ? `<p class="note">${T(waitingOn(r))} invited you by name. If you accept, they still approve each of your machines before it gets a job.</p>` : ""}
    <div class="cols"><section><h2>What it needs</h2>
      ${queued(r) ? `<table class="need"><tbody>${Object.entries(d.queue).map(([o, n]) => { const who = runners(r, o).map(T); return `<tr><th>${plural(n, "job")}</th><td>${OS_NAMES[o]}</td><td>${who.length ? `${list(who)} can run ${n === 1 ? "it" : "these"}` : Object.keys(S.machines).length ? `None of your machines can run ${n === 1 ? "it" : "these"} now` : o === "macos-arm64" ? "Needs a Mac" : o === "windows-x64" ? "No donated machine offers this yet" : o === "linux-arm64" ? "Needs an Apple silicon Mac" : "Needs a Linux or Windows PC"}</td></tr>`; }).join("")}</tbody></table><p>The oldest has waited ${d.oldest}. A job here usually takes ${plural(d.mins, "minute")}.</p>` : `<p>No jobs are waiting. A job here usually takes ${plural(d.mins, "minute")}.</p>`}
      </section><section><h2>Who helps</h2><p>${plural(d.donors, "donor")}. ${d.help === "public" ? "The maintainer lets any donor add this repo." : "The maintainer approves each machine by name."}</p>
      <p>${d.help === "public" ? "A job is stopped after 60 minutes on a machine the maintainer hasn't approved, and after 360 on one they have." : "Approved machines may run a job for up to 360 minutes."}</p></section></div>
    ${rank >= 0 ? `<section class="sec"><h2>What your machines did for it</h2>${now.length || ran.length ? `<ul class="plain-list">${now.map(([n, j]) => `<li><mark class="typed">${n}</mark> is running ${j.job}. ${runLink(j)}</li>`).join("")}${ran.map((x) => `<li>${T(x.end)} ${x.machine} ${x.reason === "no_job" ? "was offered" : "ran"} ${x.job}. ${OUTCOME(x)[1]}. ${x.reason === "no_job" ? "" : runLink(x)}</li>`).join("")}</ul>` : "<p>Nothing yet.</p>"}</section>` : ""}
    ${S.suspended || S.mine[r] ? "" : `<section class="sec last"><h2>${rank >= 0 ? "Leave or block" : "Block"}</h2><div class="row">${rank >= 0 ? `<button type="button" class="btn plain" data-act="leave" data-v="${r}">Stop helping</button>` : ""}<button type="button" class="btn stop" data-act="block" data-v="${r}">Block this repo</button><button type="button" class="link" data-act="report" data-v="${r}">Report it</button></div></section>`}`;
}

/* Donor notice -------------------------------------------------------- */
function donorNotice(repo) {
  const d = S.repos[repo]; if (!d) return missing();
  return `<div class="notice"><a class="back" href="#/repo/${repo}">Back to ${repo}</a>
    ${head(d.private ? "Before jobs from a private repo run" : "Before your first job runs", `You are adding ${T(repo)}. This is donor notice version 1.`)}
    <ul class="terms">
      <li><h2>Jobs run code you haven't read</h2><p>good-runner puts each job in a VM with no network card and destroys the VM afterwards.</p></li>
      <li><h2>There are no guarantees</h2><p>good-runner sandboxes jobs as well as it can. There are no guarantees, for you or for the project.</p></li>
      <li><h2>Jobs use your connection</h2><p>They can reach public addresses on ports 80 and 443, and they can see your public IP address. good-runner refuses connections to your home network. You see a link to every run and can block a repo at any time.</p></li>
      <li><h2>You can see what the job sees</h2><p>As the machine's owner you can read the code and secrets of the jobs it runs. ${d.help === "public" ? "The maintainer was told this before letting any donor help." : "The maintainer is told this before approving your machine."}</p></li>
      ${d.private ? `<li><h2>This repo is private</h2><p>${d.help === "public" ? "Its maintainer lets any donor run its jobs." : `${T(waitingOn(repo))} approves each machine separately.`} good-runner's connection to GitHub uses iyi's own TLS, which has not been independently audited.</p></li>` : ""}</ul>
    <div class="sign"><label class="tick"><input type="checkbox" data-gate="go"><span>I have read this and I accept it for my machines.</span></label>
      <div class="row"><button type="button" class="btn" id="go" disabled data-act="acceptdonor" data-v="${repo}">Add ${repo} to my list</button><a class="link" href="#/repo/${repo}">Don't add it</a></div></div></div>`;
}

/* 5. Machines ---------------------------------------------------------- */
const given = (n) => S.runs.filter((r) => r.machine === n && r.reason !== "no_job").reduce((a, r) => a + r.dur, 0) + (S.machines[n] ? jobsOf(S.machines[n]).reduce((a, j) => a + j.mins / 60, 0) : 0);
function machines() {
  const names = Object.keys(S.machines), add = S.suspended ? "" : `<a class="btn" href="#/machines/add">Add a machine</a>`;
  if (!names.length) return `${head("You haven't added a machine yet", "Any Apple silicon Mac, Linux PC or Windows PC that sits idle for part of the day will do. Each one gets its own key, limits and hours.", add)}<figure class="ph wide"><img src="${IMG.desk}" alt="A computer switched off under a desk"></figure>`;
  const groups = [["Needs you", (k) => k === "stop" || k === "ask"], ["Taking jobs", (k) => k === "run" || k === "idle"], ["Not taking jobs", (k) => k === "off"]];
  const up = names.filter((n) => live(S.machines[n])).length;
  return `${head(S.suspended ? "Your machines are stopped" : up ? `${up} of ${plural(names.length, "machine")} taking jobs` : "None of your machines is taking jobs", "", add)}
    ${groups.map(([t, is]) => { const g = names.filter((n) => is(stateOf(S.machines[n])[1])); return g.length ? `<section class="group"><h2>${S.suspended ? "Stopped" : t}</h2><ul class="wall">${g.map((n) => { const m = S.machines[n], s = stateOf(m), h = given(n); return `<li class="${s[1]}"><div><h3><a href="#/machines/${n}">${n}</a></h3><p>${specs(m)}</p></div><div><p class="state">${s[0]}</p><p>${m.offers.length ? "Runs " + list(m.offers.map((o) => OS_NAMES[o])) + " jobs" : "Runs nothing until you choose how"}</p></div><div>${live(m) || jobsOf(m).length ? slots(m) : ""}</div><p class="hrs">${h >= 0.05 ? h.toFixed(1) + " hours in the last day" : ""}</p></li>`; }).join("")}</ul></section>` : ""; }).join("")}`;
}

/* 4. Add a machine ------------------------------------------------------ */
const code = (c) => c.slice(0, 4) + "-" + c.slice(4);
function addMachine() {
  const sys = SYSTEMS[S.sys], e = sys.m;
  if (S.enrol === "done" && S.machines[S.added]) {
    const m = S.machines[S.added], j = m.running[0], first = S.order[0];
    const only = Object.keys(S.machines).length === 1 && first && (j || plan()[S.added]);
    const next = `<div class="row">${first ? `<a class="btn" href="#/repos">Go to my repos</a>` : `<a class="btn" href="#/find">Find a repo</a>`}<a class="btn plain" href="#/machines/${S.added}">Set its limits and hours</a></div>`;
    if (only) return `${head(j ? `${T(S.added)} is running its first job` : `${T(S.added)} is ready`)}<div class="start"><div role="status">${steps(j ? 3 : 2)}${next}</div>${spare}</div>`;
    return `${head(j ? `${T(S.added)} is running its first job` : `${T(S.added)} is ready`, j ? `${j.job} for ${T(j.repo)}. ${runLink(j)}` : !first ? "It has no repo to work for yet." : plan()[S.added] ? "Waiting for its first job. This usually takes a few seconds." : "Nothing on your list has a job it can run right now. It keeps checking.")}
      <div class="first ${j ? "on" : ""}" role="status">${slots(m)}<span>${j ? `Running on ${S.added}` : "No job yet"}</span></div>${next}`;
  }
  if (S.enrol === "match") return `<a class="back" href="#/machines/add">Start again</a>${head("Is this your machine?", "Compare the two fingerprints. If a single group differs, it isn't your machine.")}
    <div class="match"><div><h2>This page received</h2>${fp(e.fp)}<p>${T(e.name)}<br>${specs(e)}</p></div><div class="screen"><h2>${T(e.name)} shows on its screen</h2>${fp(e.fp)}<p>Key fingerprint</p></div></div>
    <div class="row"><button type="button" class="btn" data-act="enrolyes">They match, add this machine</button><button type="button" class="btn stop" data-act="enrolno">They don't match</button></div>`;
  return `<a class="back" href="#/machines">Back to your machines</a>${head("Add a machine")}
    <div class="tabs" role="group" aria-label="What system does it run?">${Object.entries(SYSTEMS).map(([k, s]) => `<button type="button" data-act="sys" data-v="${k}" data-f="sys${k}" aria-pressed="${k === S.sys}">${s.name}</button>`).join("")}</div>
    <p class="needs">${sys.needs}</p>
    <ol class="do">
      <li><div><h2>Run these on the new machine</h2><div class="cmd"><code>${sys.install}</code></div><div class="cmd"><code>good-runner enrol</code></div>
        <button type="button" class="btn plain" data-act="copycmd">Copy both</button></div>
        <div class="screen"><p>$ good-runner enrol</p><p>Enter this code at goodrunner.dev/machines/add</p><b>${code(e.code)}</b><p>It expires in 10 minutes.</p><small>Example of what it prints</small></div></li>
      <li><div><h2>Type the code it shows</h2><label class="field code"><span class="vh">Code from the machine</span><input type="text" id="code" data-f="code" maxlength="9" autocomplete="off" autocapitalize="characters" spellcheck="false" aria-describedby="codeerr"></label>
        <p class="err" id="codeerr" role="alert">${S.enrolErr}</p><button type="button" class="btn" data-act="code">Look up this machine</button></div></li>
      <li><div><h2>Check that the fingerprints match</h2><p>That is the next page. Keep the machine's screen in view.</p></div></li></ol>`;
}

function stepper(n, key, label, unit, min, max, by) {
  return `<div><span class="lab">${label}</span><div class="step"><button type="button" data-act="step" data-v="${n}|${key}|${-by}|${min}|${max}" data-f="${key}-" aria-label="Less: ${label}">${icon.less}</button><output>${S.machines[n][key]}${unit}</output><button type="button" data-act="step" data-v="${n}|${key}|${by}|${min}|${max}" data-f="${key}+" aria-label="More: ${label}">${icon.more}</button></div></div>`;
}
function machine(n) {
  const m = S.machines[n]; if (!m) return missing();
  const st = stateOf(m), on = hoursOf(m), frozen = m.state === "frozen", jobs = jobsOf(m), nx = plan()[n];
  const acts = frozen || S.suspended ? "" : m.paused || m.draining ? `<div class="acts"><button type="button" class="btn" data-act="resume" data-v="${n}" data-f="res">Resume</button></div>`
    : m.offers.length ? `<div class="acts"><div><button type="button" class="btn plain" data-act="drain" data-v="${n}" data-f="dr">Drain</button><span>Finish these jobs, then stop</span></div><div><button type="button" class="btn plain" data-act="pause" data-v="${n}" data-f="pau">Pause</button><span>Stop these jobs now</span></div></div>` : "";
  const why = frozen ? `<p>At 12:46 a request arrived carrying an older sequence number than the last one. That means two copies of this machine's key exist, so both were frozen and its running job was stopped. Every maintainer who approved it has been told.</p>
      <ol class="todo"><li>Revoke this key. A frozen key can't be used again.</li><li>Find out who copied it.</li><li><a href="#/machines/add">Add the machine again</a> with a new key.</li></ol><button type="button" class="btn stop solid" data-act="revoke" data-v="${n}">Revoke this key</button>`
    : S.suspended ? "" : m.offline ? `<p>It hasn't checked in since ${m.seen}. If it's switched off or asleep, it picks up from the top of your list when it wakes. Nothing is waiting on it.</p>`
    : m.noshow ? `<p>Three jobs in a row were offered to this machine and none of them started, so good-runner stopped offering. Check that it can still start a VM, then resume it.</p>`
    : m.isolation === "none" ? `<p>This machine has no ${T("/dev/kvm")}, so good-runner can't start a VM on it. It stays idle unless you let jobs run directly on it.</p><a class="btn plain" href="#/machines/${n}/bare-metal">Read the bare-metal warning</a>`
    : jobs.length ? `<ul class="jobs">${jobs.map((j) => `<li><mark class="typed">${j.repo}</mark><span>${j.job}</span><span>${j.mins ? `${j.mins} minutes so far` : "Just started"}</span>${runLink(j)}</li>`).join("")}</ul>` : "";
  const settings = frozen ? "" : `<section class="panel"><h2>Limits</h2><div><div class="limits">
      ${stepper(n, "slots", "Jobs at once", "", 1, 8, 1)}${stepper(n, "useCpus", "CPUs", ` of ${m.cpus}`, 1, m.cpus, 1)}${stepper(n, "useMem", "Memory", ` of ${m.mem} GB`, 2, m.mem, 2)}${stepper(n, "useDisk", "Disk", ` of ${m.disk} GB`, 20, m.disk, 20)}</div>
      <p class="soft">A job is stopped after 60 minutes, or 360 minutes if the repo's maintainer approved this machine.</p></div></section>
    <section class="panel"><h2>Hours</h2><div><p>Takes jobs ${on.length === 24 ? "all day" : on.length ? plural(on.length, "hour") + " a day" : "at no time"}, in the machine's own time. A job that has started is left to finish.</p>
      <div class="hours" role="group" aria-label="Hours">${HOURS.all.map((h) => `<button type="button" data-act="hour" data-v="${n}|${h}" data-f="h${h}" aria-pressed="${on.includes(h)}" aria-label="${h}:00 to ${h + 1}:00">${h}</button>`).join("")}</div>
      <div class="row"><button type="button" class="link" data-act="preset" data-v="${n}|all" data-f="pa">All day</button><button type="button" class="link" data-act="preset" data-v="${n}|nights" data-f="pn">Nights only</button></div></div></section>
    <section class="panel"><h2>How jobs run</h2><div>
      <p><strong>${isolation(m)}.</strong> ${m.isolation === "vm" ? "The VM has no network card and none of your folders. It is destroyed when the job ends." : m.isolation === "host" ? "Jobs can read your files and reach your home network. You accepted this on " + TODAY + "." : ""}</p>
      ${m.isolation === "host" ? `<button type="button" class="btn plain" data-act="hostoff" data-v="${n}">Stop running jobs on bare metal</button>` : m.isolation === "vm" ? `<a class="link" href="#/machines/${n}/bare-metal">Run jobs without a VM</a>` : ""}
      ${m.platform === "macos-arm64" ? `<p>${m.macos ? `<strong>macOS jobs are on</strong> for ${list(m.macos.map(T))}. You accepted Apple licence warning version 1.` : "<strong>macOS jobs are off.</strong> Apple's licence may not allow them."}</p>${m.macos ? `<button type="button" class="btn plain" data-act="macoff" data-v="${n}">Turn off macOS jobs</button>` : `<a class="link" href="#/machines/${n}/macos-jobs">Read the Apple licence warning</a>`}` : ""}</div></section>`;
  return `<a class="back" href="#/machines">Back to your machines</a>
    <div class="head"><div><h1 tabindex="-1">${T(n)}</h1><p class="state big ${st[1]}">${st[0]}${jobs.length && nx ? `. <span>Next job from ${T(nx.repo)}</span>` : ""}</p></div>${acts}</div>
    <div class="why">${why}</div>${settings}
    <section class="panel"><h2>Identity</h2><div><dl class="facts"><dt>System</dt><dd>${specs(m)}</dd><dt>Runs</dt><dd>${m.offers.length ? list(m.offers.map((o) => OS_NAMES[o])) : "Nothing yet"}</dd><dt>Approved by</dt><dd>${(m.approved || []).length ? m.approved.map(T).join("<br>") : "No maintainer yet"}</dd><dt>Fingerprint</dt><dd>${fp(m.fp)}</dd></dl>
      ${frozen || S.suspended ? "" : `<p class="soft">Revoking ends this machine's key for good. To use the machine again you add it again.</p><button type="button" class="btn stop" data-act="revoke" data-v="${n}" data-f="rev">Revoke</button>`}</div></section>`;
}

/* 6. Bare metal ------------------------------------------------------- */
function bareMetal(n) {
  const m = S.machines[n]; if (!m) return missing();
  return `<div class="notice warn"><a class="back" href="#/machines/${n}">Back to ${n}</a>
    ${head("Without a VM, a job can do anything this computer can", `You are about to let jobs run directly on ${T(n)}. They run code from people you don't know, and nothing stands between that code and the rest of the machine.`)}
    <table class="compare"><thead><tr><td></td><th>In a VM</th><th>On bare metal</th></tr></thead><tbody>
      <tr><th>Your files</th><td data-k="In a VM">Not visible to the job</td><td data-k="On bare metal">The job can read, change or delete them</td></tr>
      <tr><th>Your home network</th><td data-k="In a VM">Refused by good-runner</td><td data-k="On bare metal">The job can reach your router and other devices</td></tr>
      <tr><th>After the job</th><td data-k="In a VM">The VM and its disk are destroyed</td><td data-k="On bare metal">Whatever the job left behind stays, and can keep running</td></tr>
      <tr><th>Saved logins and keys</th><td data-k="In a VM">Not visible to the job</td><td data-k="On bare metal">The job can copy them</td></tr></tbody></table>
    <p>Only do this on a machine you would be willing to wipe, with nothing on it you mind losing. There are no guarantees.</p>
    <div class="sign"><label class="field">Type ${T(n)} to accept this<input type="text" id="typed" data-match="${n}" data-gate-for="go" autocomplete="off" autocapitalize="off" spellcheck="false"></label>
      <div class="row"><button type="button" class="btn stop solid" id="go" disabled data-act="hoston" data-v="${n}">Run jobs on bare metal</button><a class="link" href="#/machines/${n}">Keep it off</a></div></div></div>`;
}

/* 7. Apple licence ---------------------------------------------------- */
function appleNotice(n) {
  const m = S.machines[n]; if (!m || m.platform !== "macos-arm64") return missing();
  return `<div class="notice heed"><a class="back" href="#/machines/${n}">Back to ${n}</a>
    ${head("Apple's licence may not allow macOS jobs for other people", "This covers macOS jobs only. Linux jobs on this Mac are not affected. This is Apple licence warning version 1.")}
    <p>The macOS 26 licence, section 2I, says that unless Apple permits it you agree:</p>
    <blockquote class="quote">not to use the Apple Software, or any of its functionality, in connection with service bureau, time-sharing, terminal sharing or other similar types of services, whether such services are being provided within your own organization or to third parties.</blockquote>
    <p><a href="#" data-out="www.apple.com/legal/sla/docs/macOSTahoe.pdf">Read the whole licence on apple.com</a></p>
    <ul class="terms">
      <li><h2>good-runner can't tell you this is allowed</h2><p>The licence is between you and Apple. If you turn macOS jobs on, the decision and the consequences are yours.</p></li>
      <li><h2>Two at a time</h2><p>The same licence allows up to two extra copies of macOS in VMs on a Mac, for listed purposes that include software development and testing. good-runner never starts more than two.</p></li></ul>
    <div class="sign"><h2>Which repos may send macOS jobs?</h2>
      <div class="picks">${S.order.map((r) => `<label class="tick"><input type="checkbox" class="macrepo" value="${r}" data-gate="go"><span>${T(r)}${S.repos[r].queue["macos-arm64"] ? `<br>${plural(S.repos[r].queue["macos-arm64"], "macOS job")} waiting now` : ""}</span></label>`).join("") || "<p>Pick a repo first. Your list is empty.</p>"}</div>
      <label class="tick"><input type="checkbox" data-gate="go" data-must><span>I have read Apple's licence and I accept responsibility for running macOS jobs on this Mac.</span></label>
      <div class="row"><button type="button" class="btn" id="go" disabled data-act="macon" data-v="${n}">Turn on macOS jobs</button><a class="link" href="#/machines/${n}">Keep them off</a></div></div></div>`;
}

/* 8. Activity --------------------------------------------------------- */
function OUTCOME(r) {
  if (r.reason === "no_job") return ["none", "No job arrived"];
  if (r.reason === "stopped") return ["stop", "Stopped when the key was frozen"];
  return r.result === "success" ? ["pass", "Passed"] : r.result === "failure" ? ["fail", "Failed"] : ["stop", "Cancelled"];
}
const mins = (r) => Math.max(1, Math.round(r.dur * 60));
function activity() {
  const names = Object.keys(S.machines), running = names.flatMap((n) => jobsOf(S.machines[n]).map((j) => ({ ...j, n })));
  if (!S.runs.length && !running.length) return `${head("No jobs yet", "Every job your machines run is listed here, with a link to it on GitHub.", names.length && S.order.length ? "" : `<a class="btn" href="${S.order.length ? "#/machines/add" : "#/find"}">${S.order.length ? "Add a machine" : "Find a repo"}</a>`)}<figure class="ph wide"><img src="${IMG.desk}" alt="A computer switched off under a desk"></figure>`;
  const gone = [...new Set(S.runs.map((r) => r.machine))].filter((n) => !names.includes(n)), all = [...names, ...gone];
  const total = all.reduce((a, n) => a + given(n), 0), done = S.runs.filter((r) => r.reason === "completed").length, sel = S.runs.find((r) => r.id === S.run);
  const lanes = all.filter((n) => given(n) || S.runs.some((r) => r.machine === n) || (S.machines[n] || {}).offline).map((n) => {
    const m = S.machines[n];
    const bars = S.runs.filter((r) => r.machine === n).map((r) => `<button type="button" class="${OUTCOME(r)[0]}" style="left:${(r.at / 24) * 100}%;width:${(r.dur / 24) * 100}%" data-act="run" data-v="${r.id}" data-f="run${r.id}" aria-pressed="${S.run === r.id}" aria-label="${r.repo}, ended ${r.end}, ${OUTCOME(r)[1]}"></button>`).join("");
    const now = m && jobsOf(m).length ? `<i class="live" style="width:${Math.max(...m.running.map((j) => j.mins)) / 14.4 + 0.3}%"></i>` : "";
    const off = m && m.offline ? `<i class="gone" style="left:${m.seen.includes(",") ? 0 : 89}%"></i>` : m && m.state === "frozen" ? `<i class="gone froze" style="left:${(22.23 / 24) * 100}%"></i>` : "";
    return `<div class="lane">${m ? `<a class="typed" href="#/machines/${n}">${n}</a>` : T(n)}<div class="bar">${off}${bars}${now}</div><span>${given(n) ? given(n).toFixed(1) + " h" : m && m.offline ? "offline" : "0 h"}</span></div>`;
  }).join("");
  const o = sel && OUTCOME(sel);
  return `${head(`${total < 0.1 ? "Less than an hour" : total.toFixed(1) + " hours"} given in the last day`, `${running.length ? plural(running.length, "job") + " running now, " : ""}${plural(done, "job")} finished. A result from a donated machine is not release evidence, so projects should rerun anything they ship.`)}
    <div class="lanes">${lanes}<div class="ticks"><span></span><div><span>14:30</span><span>20:30</span><span>02:30</span><span>08:30</span><span>now</span></div><span></span></div></div>
    <p class="keys soft"><span><i class="key pass"></i>Passed</span><span><i class="key fail"></i>Failed</span><span><i class="key none"></i>Didn't finish</span><span><i class="key live"></i>Running now</span></p>
    ${sel ? `<section class="sel" id="sel" aria-live="polite"><div><h2>${T(sel.repo)}</h2><p>${sel.job} on ${T(sel.machine)}, ended ${sel.end}, ${plural(mins(sel), "minute")}</p></div><p class="res ${o[0]}">${icon[o[0]]}${o[1]}</p><div class="row">${sel.reason === "no_job" ? "" : runLink(sel)}<a href="#/repo/${sel.repo}">About this repo</a><button type="button" class="link" data-act="report" data-v="${sel.repo}">Report it</button>${S.blocked.includes(sel.repo) ? "<span>Blocked</span>" : `<button type="button" class="link red" data-act="block" data-v="${sel.repo}">Block this repo</button>`}<button type="button" class="link" data-act="run" data-v="${sel.id}" data-f="close">Close</button></div></section>` : `<p class="soft hint">Choose a job to open it on GitHub, report it or block its repo.</p>`}
    <table class="runs log"><thead><tr><th>Ended</th><th>Result</th><th>Job</th><th>Machine</th><th>Minutes</th><th><span class="vh">Details</span></th></tr></thead><tbody>
      ${running.map((j) => `<tr class="now"><td>Now</td><td><mark>Running</mark></td><td>${B(j.repo)}<span>${j.job}</span></td><td>${T(j.n)}</td><td>${j.mins}</td><td>${runLink(j)}</td></tr>`).join("")}
      ${(S.allRuns ? S.runs : S.runs.slice(0, 5)).map((r) => { const x = OUTCOME(r); return `<tr class="${S.run === r.id ? "on" : ""}"><td>${r.end}</td><td><span class="res ${x[0]}">${icon[x[0]]}${x[1]}</span></td><td>${B(r.repo)}<span>${r.job}</span></td><td>${T(r.machine)}</td><td>${mins(r)}</td><td><button type="button" class="link" data-act="run" data-v="${r.id}" data-f="m${r.id}" aria-label="Details of ${r.job}, ${r.end}">Details</button></td></tr>`; }).join("")}</tbody></table>
    ${S.runs.length > 5 && !S.allRuns ? `<button type="button" class="btn plain more" data-act="allruns">Show ${S.runs.length - 5} earlier jobs</button>` : ""}`;
}

/* 9. Maintainer: your repos and setup ----------------------------------- */
const helped = (r) => !!S.mine[r].publicHelp || S.donors[r].approved.some((a) => !a.frozen);
function repoState(r) {
  const d = S.mine[r], running = d.jobs.filter((j) => j.live).length;
  if (d.suspended) return ["Suspended after a report", "stop", `<a class="btn stop" href="#/setup/${r}">See why</a>`];
  if (!d.installed) return ["Not set up", "off", `<a class="btn plain" href="#/setup/${r}">Set up</a>`];
  if (running) return [`${plural(running, "job")} running on ${running === 1 ? "a donated machine" : "donated machines"}`, "run", `<a class="btn plain" href="#/setup/${r}">Open</a>`];
  if (d.bad) return [`A job in ${T(d.bad.file)} is being ignored`, "ask", `<a class="btn plain" href="#/setup/${r}">Fix it</a>`];
  if (d.jobs.length) return ["Working, nothing running now", "idle", `<a class="btn plain" href="#/setup/${r}">Open</a>`];
  return [!d.seen ? "Next: change one line in a workflow" : !helped(r) ? "Next: choose who may help" : "Ready, waiting for its first job", "idle", `<a class="btn plain" href="#/setup/${r}">${d.seen && helped(r) ? "Open" : "Continue"}</a>`];
}
function yourRepos() {
  const all = Object.keys(S.mine), n = pendingCount(), ready = all.filter((r) => S.mine[r].installed && !S.mine[r].suspended);
  if (!all.length) return head("You don't maintain a repo here", "good-runner lists the repos where your GitHub account is an admin. This account has none.");
  return `${head(n ? `${plural(n, "machine")} waiting for your answer` : ready.length ? "Your repos" : "Get donated machines for a repo", n ? "Each one can run your jobs once you approve it." : ready.length ? "" : "Pick a repo to set up. It takes three steps: install the App, change one line in a workflow, and choose who may help.", n ? `<a class="btn" href="#/donors">Answer them</a>` : "")}
    <section class="group">${n ? "<h2>Your repos</h2>" : ""}<ul class="wall repos">${all.map((r) => { const s = repoState(r), d = S.mine[r], p = S.donors[r].pending.length; return `<li class="${s[1]}"><div><h3><a href="#/setup/${r}">${wbr(r)}</a></h3><p>${d.private ? "Private" : "Public"}${d.installed ? d.publicHelp ? ", any donor may help" : ", only machines you approve" : ""}</p></div><div><p class="state">${s[0]}</p>${p ? `<p><a href="#/donors">${plural(p, "machine")} waiting for your answer</a></p>` : ""}</div><div class="go">${s[2]}</div></li>`; }).join("")}</ul></section>
    ${ready.length ? "" : `<figure class="ph wide"><img src="${IMG.bench}" alt="A person working at a laptop on a kitchen table beside a rainy window"></figure>`}`;
}
function setup(repo) {
  const d = S.mine[repo]; if (!d) return missing();
  const label = `good-runner/${S.label}/\${{ github.run_id }}`, x = S.donors[repo], okd = x.approved.length, s = repoState(repo);
  const top = `<a class="back" href="#/setup">Back to your repos</a>`;
  if (d.suspended) return `${top}${head(T(wbr(repo)))}<section class="halt box"><div><h2>This repo is suspended</h2><p>A donor reported it on 18 Dec 2026 for jobs that mined coins. No donated machine takes its jobs. Jobs that ask for a good-runner label stay queued on GitHub until they time out.</p><button type="button" class="btn" data-act="appeal">Write to good-runner's maintainer</button></div></section>`;
  const can = `The App asks for the ${T("Administration: write")} permission, because GitHub requires that to register a runner. The same permission can delete the repo, edit branch protection and manage collaborators. good-runner keeps the App's key in Google Cloud KMS and uses it only to register and remove runners.`;
  const used = d.seen || d.jobs.length || d.bad, who = helped(repo);
  const n = (i, ok) => `<span class="n">${ok ? icon.pass : i}</span>`;
  const now = !d.installed ? 1 : !used || d.bad ? 2 : !who && !d.jobs.length ? 3 : 4;
  return `${top}${head(T(wbr(repo)), `<span class="state ${s[1]}">${s[0]}</span>${x.pending.length ? `. <a href="#/donors">${plural(x.pending.length, "machine")} waiting for your answer</a>` : ""}`)}
    <ol class="setup">
    <li class="${d.installed ? "done" : "now"}">${n(1, d.installed)}<div><h2>${d.installed ? "The GitHub App is installed" : "Install the GitHub App"}</h2>
      ${d.installed ? `<details><summary>What the App can do</summary><p>${can}</p></details>` : `<p>${can}</p><button type="button" class="btn" data-act="install" data-v="${repo}">Install on GitHub</button>`}</div></li>
    <li class="${!d.installed ? "later" : now === 2 ? "now" : "done"}">${n(2, d.installed && used && !d.bad)}<div><h2>${used && !d.bad ? "A workflow asks for donated machines" : "Change one line in a workflow"}</h2>
      ${!d.installed ? "<p>Tell GitHub which jobs may go to a donated machine.</p>" : `${d.bad ? `<p class="note caution">${T(d.bad.file)} line ${d.bad.line} has no run id, so good-runner ignores that job.</p><div class="diff typed"><p><span>Now</span>runs-on: ${d.bad.has}</p><p><span>Change to</span>runs-on: ${d.bad.has}/<mark class="next">\${{ github.run_id }}</mark></p></div>` : ""}
      <${used ? "details><summary>Get the label" + (d.bad ? " for another system" : "") + "</summary" : "div"}>
        <div class="labels"><label class="field">Run on<select data-act="label" data-f="label">${Object.entries(OS_NAMES).map(([k, v]) => `<option value="${k}" ${k === S.label ? "selected" : ""}>${v}</option>`).join("")}</select></label>
        <label class="field">Use this for runs-on<textarea id="label" readonly rows="1" spellcheck="false">${esc(label)}</textarea></label><button type="button" class="btn ${used ? "plain" : ""}" data-act="copylabel" data-v="${repo}" data-f="copy">Copy</button></div>
        <div class="yaml typed" tabindex="0" aria-label="Workflow example">jobs:
  test:
    runs-on: <mark class="next">${label.replaceAll("/", "/<wbr>")}</mark>
    steps:
      - uses: actions/checkout@v5</div>
        <p class="soft">The run id has to be there. It ties the runner to one run, so a donated machine can't be handed a different one.</p>
      </${used ? "details" : "div"}>`}</div></li>
    <li class="${!d.installed || (now < 3 && !who) ? "later" : now === 3 ? "now" : "done"}">${n(3, d.installed && who)}<div><h2>${d.publicHelp ? "Any donor may help" : who ? "Only machines you approve may help" : d.private ? "Invite a donor and approve a machine" : "Choose who may help"}</h2>
      ${!d.installed ? "<p>Only machines you approve, or any donor who picks the repo.</p>" : d.private && !d.publicHelp ? `
        <p>You invite donors by name, then approve each of their machines.</p>
        <p class="note caution">A donor can read this repo's code and secrets. good-runner uses iyi's own TLS, which has not been independently audited. Signing keys do not belong on donated hardware.</p>
        <div class="labels two"><label class="field">Invite a donor by GitHub login<input type="text" id="login" data-f="login" autocomplete="off" autocapitalize="off" spellcheck="false"></label><button type="button" class="btn" data-act="invite" data-v="${repo}">Send invitation</button></div>
        ${x.invited.length ? `<p>Invited, no answer yet: ${list(x.invited.map(T))}</p>` : ""}${okd ? `<p>You have approved ${plural(okd, "machine")}. <a href="#/donors">See ${okd > 1 ? "them" : "it"}</a></p>` : ""}
        <p>You can also let any donor help, with no approval. Strangers would then read this repo's private code and secrets.</p><a class="btn plain" href="#/setup/${repo}/public-help">Read the open help notice</a>`
      : d.publicHelp ? `<p>${T(d.publicHelp.by)} accepted ${helpName(d).toLowerCase()} notice version ${d.publicHelp.version} on ${d.publicHelp.at}. Every job that asks for a good-runner label may go to any donor who chose this repo.${d.private ? " They can read its private code and secrets, and anyone with its name can join." : ""}</p>
        <div class="limits"><div><span class="lab">Jobs at once on machines you haven't approved</span><div class="step"><button type="button" data-act="maxjobs" data-v="${repo}|-5" data-f="mj-" aria-label="Fewer jobs">${icon.less}</button><output>${d.maxJobs}</output><button type="button" data-act="maxjobs" data-v="${repo}|5" data-f="mj+" aria-label="More jobs">${icon.more}</button></div></div></div>
        <button type="button" class="btn stop" data-act="helpoff" data-v="${repo}">Turn off ${helpName(d).toLowerCase()}</button>`
      : `<p>${okd ? `You have approved ${plural(okd, "machine")}. <a href="#/donors">See them</a>` : "You haven't approved any machine. Requests appear here when a donor asks to help."}</p>
        <p>You can also take help from any donor who picks this repo. You get more machines, but strangers run your jobs.</p><a class="btn plain" href="#/setup/${repo}/public-help">Read the public help notice</a>`}</div></li>
    <li class="${d.jobs.length ? "done" : now === 4 ? "now" : "later"}">${n(4, d.jobs.length)}<div><h2>${d.jobs.length ? "Jobs on donated machines" : "Your first donated job"}</h2>
      ${d.jobs.length ? `<table class="runs"><tbody>${d.jobs.map((j) => { const o = j.live ? null : OUTCOME({ result: j.result, reason: "completed" }); return `<tr><td>${o ? `<span class="res ${o[0]}">${icon[o[0]]}${o[1]}</span>` : "<mark>Running</mark>"}</td><td>${B(j.job)}<span>${j.when}</span></td><td>${T(j.machine)}<span>${j.who}</span></td><td>${runLink({ ...j, repo })}</td></tr>`; }).join("")}</tbody></table><p class="soft">A result from a donated machine is not release evidence. Rerun on a runner you trust before you ship.</p>`
      : `<p role="status">${d.installed && used && who ? "Waiting for a donor's machine to take it. It appears here when one does." : "It appears here once the steps above are done."}</p>`}</div></li></ol>`;
}
// A private repo has a notice of its own, numbered apart from the public one.
const helpName = (d) => (d.private ? "Open help" : "Public help");
function openHelp(repo) {
  const must = (words) => `<label class="tick"><input type="checkbox" data-gate="go" data-must><span>${words}</span></label>`;
  return `<div class="notice warn"><a class="back" href="#/setup/${repo}">Back to setup</a>
    ${head("Open help lets strangers read this private repo", `For ${T(repo)}. This is open help notice version 1, for private repos only.`)}
    <ul class="terms">
      <li><h2>They can read your private code</h2><p>Any donor can run this repo's jobs, with no approval from you. The machine's owner can read all the code a job checks out.</p></li>
      <li><h2>They can read every secret the job sees</h2><p>That is the job's ${T("GITHUB_TOKEN")} and every secret it is given.</p></li>
      <li><h2>They can keep copies</h2><p>Turning this off stops new jobs. It doesn't take back anything a donor has already read or saved.</p></li>
      <li><h2>Anyone with the name can join</h2><p>good-runner doesn't list the repo or show it in search. But anyone who knows or guesses ${T(repo)} can see that it exists and donate to it.</p></li>
      <li><h2>They can fake a result or poison a cache</h2><p>good-runner can't detect it. Rerun on a runner you trust before you ship.</p></li>
      <li><h2>The connection hasn't been audited</h2><p>good-runner uses iyi's own TLS, which has not been independently audited. Signing keys do not belong on donated hardware.</p></li>
      <li><h2>There are no guarantees</h2><p>good-runner sandboxes jobs as well as it can. There are no guarantees, for the project or for the donor.</p></li></ul>
    <div class="sign">
      ${must("I understand that strangers can read this repo's private code and every secret its jobs see.")}
      ${must("I understand that they can keep copies after I turn this off.")}
      ${must("I understand that anyone who knows or guesses the name can join.")}
      ${must(`I accept this risk for ${T(repo)}.`)}
      <div class="row"><button type="button" class="btn stop solid" id="go" disabled data-act="helpon" data-v="${repo}">Accept and open it to any donor</button><a class="link" href="#/setup/${repo}">Leave it off</a></div>
      <p class="soft">Your login, the date and the notice version are recorded. You can turn it off at any time. If the repo becomes public, it turns off by itself.</p></div></div>`;
}
function publicHelp(repo) {
  const d = S.mine[repo]; if (!d) return missing();
  if (d.private) return openHelp(repo);
  return `<div class="notice"><a class="back" href="#/setup/${repo}">Back to setup</a>
    ${head("Public help means strangers run your jobs", `For ${T(repo)}. This is public help notice version 1.`)}
    <ul class="terms">
      <li><h2>They can read your secrets</h2><p>The machine's owner can read the code, the job's ${T("GITHUB_TOKEN")} and every secret the job is given.</p></li>
      <li><h2>They can fake a result</h2><p>A green check from a donated machine is not release evidence. good-runner can't detect a faked one. Rerun on a runner you trust before you ship.</p></li>
      <li><h2>They can poison caches</h2><p>A cache saved by a donated job can be restored later by your release job.</p></li>
      <li><h2>There is no check per job</h2><p>Every job in this repo that asks for a good-runner label may go to any donor who chose the repo.</p></li>
      <li><h2>There are no guarantees</h2><p>good-runner sandboxes jobs as well as it can. There are no guarantees, for the project or for the donor.</p></li></ul>
    <div class="sign">
      <label class="tick"><input type="checkbox" data-gate="go" data-must><span>I understand that any donor can read what these jobs can read, including secrets.</span></label>
      <label class="tick"><input type="checkbox" data-gate="go" data-must><span>I won't treat a donated result as release evidence.</span></label>
      <label class="tick"><input type="checkbox" data-gate="go" data-must><span>I accept this risk for ${T(repo)}.</span></label>
      <div class="row"><button type="button" class="btn" id="go" disabled data-act="helpon" data-v="${repo}">Accept and turn on public help</button><a class="link" href="#/setup/${repo}">Leave it off</a></div>
      <p class="soft">Your login, the date and the notice version are recorded. You can turn it off at any time.</p></div></div>`;
}

/* 10. Requests from donors ---------------------------------------------- */
function donors() {
  const n = pendingCount(), all = Object.entries(S.donors), ok = all.filter(([, x]) => x.approved.length);
  const TLS = "This repo is private. good-runner uses iyi's own TLS, which has not been independently audited. Signing keys do not belong on donated hardware.";
  return `${head(n ? `${plural(n, "machine")} waiting for your answer` : "Nobody is waiting for an answer", n ? "You approve a machine, not a person. The same donor asks again for each one." : "Requests appear here when a donor asks to help one of your repos.")}
    ${all.filter(([, x]) => x.pending.length).map(([r, x]) => `<section class="group"><h2>To help <a href="#/setup/${r}">${T(wbr(r))}</a></h2>${S.mine[r].private ? `<p class="note caution">${TLS}</p>` : ""}
      <ul class="asks">${x.pending.map((p, i) => `<li><div><h3>${T(p.who)}</h3><p>${github(p.who, "GitHub profile")}, joined ${p.since}<br>${p.here}</p><p class="can">This person can read your code and secrets.</p></div>
        <div><h3>${T(p.machine)}</h3><p>${OS_NAMES[p.platform]}, ${p.hw}<br>${p.isolation === "vm" ? "Each job gets its own VM" : `<strong class="red">Bare metal, no VM.</strong> What one job leaves behind, the next one can read.`}</p><p>Fingerprint ${T(p.fp)}<br>Asked: ${p.asked}</p></div>
        <div class="go"><button type="button" class="btn ${p.isolation === "host" ? "plain" : ""}" data-act="approve" data-v="${r}|${i}">Approve ${p.machine}</button><button type="button" class="btn plain" data-act="refuse" data-v="${r}|${i}">Refuse</button></div></li>`).join("")}</ul></section>`).join("")}
    <section class="group"><h2>Machines you approved</h2>${ok.length ? `<table class="runs given"><thead><tr><th>Machine</th><th>For</th><th>Approved</th><th></th></tr></thead><tbody>${ok.flatMap(([r, x]) => x.approved.map((a, i) => `<tr><td>${B(a.machine)}<span>${a.who}, ${OS_NAMES[a.platform]}, ${a.isolation === "vm" ? "VM" : "bare metal"}</span></td><td>${T(wbr(r))}<span>Fingerprint ${a.fp}</span></td><td>${a.frozen ? `<strong class="red">Frozen: its key was copied</strong><span>It gets no jobs. Change any secret it could have read.</span>` : `${a.since}<span>by ${a.by}</span>`}</td><td><button type="button" class="btn stop" data-act="unapprove" data-v="${r}|${i}">Revoke</button></td></tr>`)).join("")}</tbody></table>` : "<p>None yet.</p>"}</section>`;
}
const curl = (h) => h.replace(/(\w)'(\w)/g, "$1\u2019$2");
const missing = () => `${head("That page isn't here")}<a class="btn" href="#/repos">Go to my repos</a>`;

/* Routing -------------------------------------------------------------- */
let lastRoute = null, timers = [];
const later = (f, ms) => timers.push(setTimeout(f, ms));
function render() {
  let route = location.hash || "#/", html, side = "donor";
  const p = route.slice(2).split("/"), pair = (i) => `${p[i]}/${p[i + 1]}`;
  if (route === "#/") html = S ? null : landing();
  else if (!S) { if (p[0] !== "signin") back = route; side = /^#\/(setup|donors)/.test(back) ? "maint" : "donor"; html = signin(); }
  else {
    let b;
    if (p[0] === "repos") b = repos();
    else if (p[0] === "find") b = find();
    else if (p[0] === "repo") b = repoPage(pair(1));
    else if (p[0] === "notice") b = donorNotice(pair(1));
    else if (p[0] === "machines") b = !p[1] ? machines() : p[1] === "add" ? addMachine() : p[2] === "bare-metal" ? bareMetal(p[1]) : p[2] === "macos-jobs" ? appleNotice(p[1]) : machine(p[1]);
    else if (p[0] === "activity") b = activity();
    else if (p[0] === "setup") { side = "maint"; b = !p[1] ? yourRepos() : p[3] === "public-help" ? publicHelp(pair(1)) : setup(pair(1)); }
    else if (p[0] === "donors") { side = "maint"; b = donors(); }
    else b = missing();
    html = frame(side, route, b);
  }
  if (html === null) return go("#/repos"); // signed in: the front door is your own list
  const moved = route !== lastRoute, had = document.activeElement && document.activeElement.dataset ? document.activeElement.dataset.f : null;
  const open = moved ? [] : $$("details").map((d) => d.open);
  document.body.className = side + (S ? "" : " out");
  $("#app").innerHTML = curl(html);
  $$("details").forEach((d, i) => { if (open[i]) d.open = true; });
  if (moved) { scrollTo(0, 0); const h = $("h1"); if (h && lastRoute !== null) h.focus({ preventScroll: true }); }
  else if (had) refocus(had);
  lastRoute = route;
}
function refocus(f) {
  const el = $(`[data-f="${CSS.escape(f)}"]`); if (!el) return;
  (el.disabled ? $$("button:not([disabled])", el.parentNode)[0] || el : el).focus({ preventScroll: true });
}
const go = (h) => { if (location.hash === h) render(); else location.hash = h; };
addEventListener("hashchange", render);

let toastT;
function toast(t) { const el = $("#toast"); el.textContent = t; el.className = "on"; clearTimeout(toastT); toastT = setTimeout(() => (el.className = ""), 3600); }
function ask({ title, body, yes, danger, need, done }) {
  const d = $("#ask");
  d.innerHTML = curl(`<h2>${title}</h2>${body}${need ? `<label class="tick"><input type="checkbox" data-gate="askyes" data-must><span>${need}</span></label>` : ""}<div class="row">${yes ? `<button type="button" class="btn ${danger ? "stop solid" : ""}" id="askyes" ${need ? "disabled" : ""}>${yes}</button>` : ""}<button type="button" class="link" id="askno">${yes ? "Cancel" : "Close"}</button></div>`);
  $("#askno").onclick = () => d.close();
  if (yes) $("#askyes").onclick = () => { d.close(); done(); };
  d.showModal();
}
async function clip(text, said) {
  let ok = false;
  try { await navigator.clipboard.writeText(text); ok = true; } catch {
    const t = document.createElement("textarea"); t.value = text; document.body.append(t); t.select(); try { ok = document.execCommand("copy"); } catch {} t.remove();
  }
  toast(ok ? said : "This browser blocked copying. Select the text and copy it yourself.");
}

/* Actions -------------------------------------------------------------- */
const swap = (i, j) => { [S.order[i], S.order[j]] = [S.order[j], S.order[i]]; render(); toast(`${S.order[j]} is now number ${j + 1}`); };
// Free slots fill a moment after something changes.
const soon = (ms = 1600) => { const who = S; later(() => { if (S !== who) return; const took = fill(); if (took.length) { const f = document.activeElement && document.activeElement.matches("input,textarea,select"); if (!f && !$("#ask").open && !$(".drag")) render(); toast(took.map(([n, r]) => `${n} took a job from ${r}`).join(". ")); } }, ms); };
// A repo that is set up gets its first donated job.
const soonJob = (r) => { const who = S, d = S.mine[r], ready = () => S === who && !d.jobs.length && d.seen && helped(r); if (!ready()) return; later(() => { if (!ready()) return; const a = S.donors[r].approved.find((m) => !m.frozen) || { who: "joost-verhage", machine: "attic-server" }; d.jobs.push({ job: "ci / test", who: a.who, machine: a.machine, run: "18274661207", when: "Now, just started", live: true }); if (/^#\/setup/.test(location.hash) && !$("#ask").open) render(); toast(`${a.machine} took a job from ${r}`); }, 3000); };
const ACT = {
  signin(v) { back = v; go("#/signin"); },
  be(v) { fresh(v); const to = back && back !== "#/signin" ? back : "#/repos"; back = ""; go(to); },
  signout() { timers.forEach(clearTimeout); timers = []; S = null; back = ""; $("#toast").className = ""; go("#/signin"); },
  jump(v) { document.getElementById(v).scrollIntoView({ behavior: matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth" }); },
  demo(v, el) { const [i, by] = v.split("|").map(Number), f = el.dataset.f; [demo[i], demo[i + by]] = [demo[i + by], demo[i]]; $("#demo").innerHTML = demoHtml(); refocus(f); },
  up(v) { swap(+v, +v - 1); },
  down(v) { swap(+v, +v + 1); },
  leave(v) { ask({ title: `Stop helping ${v}?`, body: `<p>Your machines take no more of its jobs. Any job already running finishes.</p>`, yes: "Stop helping", done() { S.order = S.order.filter((r) => r !== v); go("#/repos"); toast(`${v} is off your list`); } }); },
  commit(v) { if (S.noticeAt) { S.order.push(v); render(); toast(`${v} is number ${S.order.length} on your list`); soon(); } else go("#/notice/" + v); },
  ask(v) { ask({ title: `Ask to help ${v}?`, body: `<p>The maintainer sees your GitHub login and, for each machine, its name, size and key fingerprint. They are told you can read the repo's code and secrets.</p>`, yes: "Ask to help", done() { S.asked.push(v); render(); } }); },
  acceptdonor(v) { S.noticeAt = TODAY; if (!S.order.includes(v)) S.order.push(v); S.invites = S.invites.filter((r) => r !== v); if (S.repos[v].private) S.ok[v] = {}; go("#/repos"); toast(`${v} is number ${S.order.length} on your list`); soon(); },
  onlymine(v, el) { S.onlyMine = el.checked; $("#found").innerHTML = curl(results()); },
  sys(v) { S.sys = v; S.enrolErr = ""; render(); },
  copycmd() { clip(`${SYSTEMS[S.sys].install}\ngood-runner enrol`, "Both commands copied"); },
  code() {
    const v = $("#code").value.toUpperCase().replace(/[^A-Z0-9]/g, ""), hit = Object.entries(SYSTEMS).find(([, s]) => s.m.code === v);
    if (hit && !S.machines[hit[1].m.name]) { S.sys = hit[0]; S.enrol = "match"; S.enrolErr = ""; render(); scrollTo(0, 0); $("h1").focus({ preventScroll: true }); return; }
    S.enrolErr = v.length < 8 ? "The code has eight letters and numbers." : hit ? "That code has been used. Run good-runner enrol again for a new one." : "No machine is waiting with that code. Check it, or run good-runner enrol again if it's older than 10 minutes.";
    $("#codeerr").textContent = S.enrolErr; $("#code").focus();
  },
  enrolyes() {
    const { code: _, ...e } = SYSTEMS[S.sys].m;
    S.machines[e.name] = { ...e, isolation: "vm", state: "active", seen: "now", slots: 1, useCpus: Math.ceil(e.cpus / 2), useMem: e.mem / 2, useDisk: 80, running: [], hours: "all" };
    S.added = e.name; S.enrol = "done"; render(); scrollTo(0, 0); $("h1").focus({ preventScroll: true }); soon(2600);
  },
  enrolno() { S.enrol = "code"; S.enrolErr = "Refused. That machine was not added and its code no longer works."; render(); scrollTo(0, 0); },
  step(v) { const [n, k, by, min, max] = v.split("|"), m = S.machines[n]; m[k] = Math.min(+max, Math.max(+min, m[k] + +by)); render(); if (k === "slots") m.slots < m.running.length ? toast("Jobs already running will finish first") : soon(); },
  hour(v) { const [n, h] = v.split("|"), m = S.machines[n], s = new Set(hoursOf(m)); s.has(+h) ? s.delete(+h) : s.add(+h); m.set = [...s].sort((a, b) => a - b); render(); soon(); },
  preset(v) { const [n, k] = v.split("|"); S.machines[n].hours = k; delete S.machines[n].set; render(); soon(); },
  drain(v) { S.machines[v].draining = true; render(); toast(`${v} takes no more jobs`); },
  pause(v) { const m = S.machines[v], stop = () => { m.paused = true; m.running = []; render(); }; m.running.length ? ask({ title: `Pause ${v} now?`, body: `<p>${m.running.length === 1 ? "The job it's running stops" : `The ${m.running.length} jobs it's running stop`}, and the maintainers have to rerun. Drain instead if you can wait for them to finish.</p>`, yes: "Pause now", danger: true, done: stop }) : stop(); },
  resume(v) { const m = S.machines[v]; m.paused = m.draining = m.noshow = false; render(); toast(`${v} is taking jobs again`); soon(); },
  revoke(v) { ask({ title: `Revoke ${v}?`, body: `<p>Its key stops working for good and any job it's running stops. Maintainers who approved it have to approve the new key if you add it again.</p>`, yes: "Revoke", danger: true, done() { delete S.machines[v]; go("#/machines"); toast(`${v} is revoked`); } }); },
  hoston(v) { const m = S.machines[v]; m.was = [m.isolation, m.offers]; m.isolation = "host"; m.offers = [m.platform]; go("#/machines/" + v); toast(`${v} runs jobs on bare metal`); soon(); },
  hostoff(v) { const m = S.machines[v]; [m.isolation, m.offers] = m.was; render(); },
  macon(v) { const m = S.machines[v]; m.macos = $$(".macrepo:checked").map((e) => e.value); m.offers = ["linux-arm64", "macos-arm64"]; go("#/machines/" + v); toast("macOS jobs are on"); },
  macoff(v) { const m = S.machines[v]; m.macos = false; m.offers = ["linux-arm64"]; render(); },
  run(v) { const was = S.run; S.run = was === +v ? null : +v; render(); const el = $("#sel"); if (el) { const b = el.getBoundingClientRect(); if (b.top < 0 || b.bottom > innerHeight) el.scrollIntoView({ block: "center" }); } else if (was) refocus("m" + was); },
  allruns() { S.allRuns = true; render(); refocus("m" + S.runs[5].id); },
  block(v) { ask({ title: `Block ${v}?`, body: `<p>It comes off your list and none of your machines takes its jobs again. The project isn't told.</p>`, yes: "Block this repo", danger: true, done() { S.blocked.push(v); S.order = S.order.filter((r) => r !== v); S.invites = S.invites.filter((r) => r !== v); location.hash.startsWith("#/repo/") ? go("#/repos") : render(); toast(`${v} is blocked`); } }); },
  unblock(v) { S.blocked = S.blocked.filter((r) => r !== v); render(); },
  report(v) { ask({ title: `Report ${v}`, body: `<p>The report and the run link go to the maintainer of good-runner, who can suspend the repo.</p><label class="field">What did the job do?<input type="text" autocomplete="off"></label>`, yes: "Send report", done() { toast("Report sent"); } }); },
  appeal() { ask({ title: "Write to the maintainer of good-runner", body: `<p>Abuse reports and suspensions are read by a person.</p><label class="field">Message<input type="text" autocomplete="off"></label>`, yes: "Send", done() { toast("Message sent"); } }); },
  install(v) { ask({ title: "GitHub asks you to install goodrunner-app", body: `<p>On GitHub you choose the repo and see the permission it asks for, ${T("Administration: write")}. GitHub then sends you back here.</p>`, yes: "Install", done() { S.mine[v].installed = true; render(); scrollTo(0, 0); toast("The App is installed"); } }); },
  label(v, el) { S.label = el.value; render(); },
  copylabel(v) { clip($("#label").value, "Label copied"); const who = S, d = S.mine[v]; if (!d.seen && !d.jobs.length && !d.bad) later(() => { if (S !== who) return; d.seen = true; if (location.hash.endsWith(v) && !$("#ask").open) render(); toast("A workflow run asked for this label"); soonJob(v); }, 3400); },
  invite(v) { const l = $("#login").value.trim().replace(/^@/, ""); if (!/^[a-z\d](?:[a-z\d-]{0,38})$/i.test(l)) { toast("Type a GitHub login"); $("#login").focus(); return; } S.donors[v].invited.push(esc(l)); render(); toast(`${l} is invited`); },
  helpon(v) { S.mine[v].publicHelp = { by: S.me, at: TODAY, version: 1 }; go("#/setup/" + v); toast(helpName(S.mine[v]) + " is on"); soonJob(v); },
  helpoff(v) { ask({ title: `Turn off ${helpName(S.mine[v]).toLowerCase()}?`, body: `<p>Only machines you approved get new jobs. Jobs already running finish. Donors keep whatever they have already read.</p>`, yes: "Turn off " + helpName(S.mine[v]).toLowerCase(), danger: true, done() { S.mine[v].publicHelp = null; render(); } }); },
  maxjobs(v) { const [r, by] = v.split("|"); S.mine[r].maxJobs = Math.min(100, Math.max(5, S.mine[r].maxJobs + +by)); render(); },
  approve(v) { const [r, i] = v.split("|"), p = S.donors[r].pending[i], priv = S.mine[r].private; ask({ title: `Approve ${p.machine}?`, body: `<p>${T(p.who)} will be able to read the code of ${T(r)} and every secret its jobs are given.${p.isolation === "host" ? " This machine has no VM, so one job can read what another left behind." : ""}${priv ? " iyi's TLS has not been independently audited." : ""} There are no guarantees.</p><p>Fingerprint ${T(p.fp)}</p>`, need: priv ? `I trust ${p.who} with this repo's code and secrets, and no signing keys reach these jobs.` : `I trust ${p.who} with this repo's code and secrets.`, yes: "Approve", done() { S.donors[r].pending.splice(i, 1); S.donors[r].approved.push({ ...p, since: TODAY, by: S.me }); render(); toast(`${p.machine} is approved`); soonJob(r); } }); },
  refuse(v) { const [r, i] = v.split("|"), p = S.donors[r].pending.splice(i, 1)[0]; render(); toast(`${p.machine} is refused`); },
  unapprove(v) { const [r, i] = v.split("|"), a = S.donors[r].approved[i]; ask({ title: `Revoke ${a.machine}?`, body: `<p>It gets no more jobs from ${T(r)}. ${T(a.who)} may still have anything it already read, so change the secrets it saw.</p>`, yes: "Revoke", danger: true, done() { S.donors[r].approved.splice(i, 1); render(); } }); },
};

/* Everything is delegated from the document, because a published copy runs in a sandbox that blocks links and forms. */
document.addEventListener("click", (e) => {
  const out = e.target.closest("[data-out]");
  if (out) { e.preventDefault(); ask({ title: "This opens another site", body: `<p>In the product this link goes to:</p><p class="typed" style="overflow-wrap:anywhere">${out.dataset.out}</p>` }); return; }
  const b = e.target.closest("[data-act]");
  if (b && b.tagName !== "SELECT" && b.type !== "checkbox") { e.preventDefault(); if (!b.disabled) ACT[b.dataset.act](b.dataset.v, b); return; }
  const a = e.target.closest('a[href^="#/"]');
  if (a) { e.preventDefault(); const h = a.getAttribute("href"); if (h === "#/machines/add") { S.enrol = "code"; S.enrolErr = ""; } go(h); }
}, true);
function gates(id) {
  const all = $$(`[data-gate="${id}"]`), must = all.filter((x) => x.hasAttribute("data-must")), any = all.filter((x) => !x.hasAttribute("data-must"));
  document.getElementById(id).disabled = !(must.every((x) => x.checked) && (!any.length || any.some((x) => x.checked)));
}
document.addEventListener("change", (e) => {
  const t = e.target;
  if (t.dataset.gate) gates(t.dataset.gate);
  else if (t.dataset.act) ACT[t.dataset.act](t.dataset.v, t);
});
document.addEventListener("input", (e) => {
  const t = e.target;
  if (t.id === "q") { S.query = t.value; $("#found").innerHTML = curl(results()); }
  if (t.dataset.match) document.getElementById(t.dataset.gateFor).disabled = t.value.trim() !== t.dataset.match;
  if (t.id === "code") { const v = t.value.toUpperCase().replace(/[^A-Z0-9]/g, "").slice(0, 8); t.value = v.length > 4 ? code(v) : v; }
});
document.addEventListener("keydown", (e) => {
  if (e.key === "Enter" && e.target.id === "code") ACT.code();
  if (e.key === "Enter" && e.target.id === "login") $('[data-act="invite"]').click();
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
  e.preventDefault(); grip.focus({ preventScroll: true });
  const li = grip.closest("li"), ol = li.parentNode; let from = e.clientY, y = from, moved = false, frame = 0;
  grip.setPointerCapture(e.pointerId); li.classList.add("drag");
  const place = () => {
    if (Math.abs(y - from) > 3) moved = true;
    // Only the neighbours move in the document: detaching the dragged row would drop its pointer capture.
    for (let prev; (prev = li.previousElementSibling) && from - y > prev.offsetHeight / 2;) { from -= prev.offsetHeight; ol.insertBefore(prev, li.nextElementSibling); }
    for (let nxt; (nxt = li.nextElementSibling) && y - from > nxt.offsetHeight / 2;) { from += nxt.offsetHeight; ol.insertBefore(nxt, li); }
    const low = li.previousElementSibling ? -Infinity : -12, high = li.nextElementSibling ? Infinity : 12;
    li.style.transform = `translateY(${Math.min(high, Math.max(low, y - from))}px)`;
    $$("li", ol).forEach((x, i) => { $(".n", x).textContent = i + 1; });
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
    li.classList.remove("drag");
    S.order = $$("li", ol).map((x) => x.dataset.repo); render();
    if (moved) toast(`${li.dataset.repo} is now number ${S.order.indexOf(li.dataset.repo) + 1}`);
  };
  grip.addEventListener("pointermove", move); grip.addEventListener("pointerup", up); grip.addEventListener("pointercancel", up);
});

render();
