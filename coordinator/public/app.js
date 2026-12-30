"use strict";
// Every page works without this file. It adds what a page can't do alone:
// changes without a reload, dragging, copying, and times in the reader's zone.
const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];

/* Times: written in UTC, said in the reader's own ---------------------- */
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const two = (n) => String(n).padStart(2, "0");
function say(iso, show) {
  const at = new Date(iso), clock = `${two(at.getHours())}:${two(at.getMinutes())}`, day = `${at.getDate()} ${MONTHS[at.getMonth()]} ${at.getFullYear()}`;
  if (show === "clock") return clock;
  if (show === "day") return day;
  const midnight = new Date(); midnight.setHours(0, 0, 0, 0);
  const near = at >= midnight ? "Today" : at >= midnight - 864e5 ? "Yesterday" : "";
  if (near) return `${show === "inline" ? near.toLowerCase() : near}, ${clock}`;
  return `${day}, ${clock}`;
}

/* What a fresh page, or a fresh part of one, needs ---------------------- */
function dress(root) {
  for (const t of $$("time[data-show]", root)) t.textContent = say(t.dateTime, t.dataset.show);
  for (const f of $$("form[data-zone]", root)) f.elements.zone.value = Intl.DateTimeFormat().resolvedOptions().timeZone;
  for (const b of $$("[data-gated]", root)) gate(b.form);
  // A question's button waits for its box as well.
  for (const box of $$("dialog input[type=checkbox][required]", root)) gate(box.form);
}
// The server checks all of this again: a button only waits so it reads true.
function gate(form) {
  const button = $("[data-gated]", form) || $("button:not([type=button])", form), any = $$("[data-any]", form), match = $("[data-match]", form);
  button.disabled = !($$("input[required]", form).every((i) => (i.type === "checkbox" ? i.checked : i.value.trim()))
    && (!any.length || any.some((i) => i.checked)) && (!match || match.value.trim() === match.dataset.match));
}

let quiet;
function toast(words) {
  const el = $("#toast"); if (!el) return;
  el.textContent = words; el.className = "on";
  clearTimeout(quiet); quiet = setTimeout(() => (el.className = ""), 3600);
}

/* Changing a page in place ---------------------------------------------- */
let visit = 0;
function show(html, url, moved) {
  const next = new DOMParser().parseFromString(html, "text/html"), focus = document.activeElement && document.activeElement.dataset ? document.activeElement.dataset.f : null;
  const open = moved ? [] : $$("details").map((d) => d.open);
  document.title = next.title;
  document.body.className = next.body.className;
  if (next.body.dataset.refresh) document.body.dataset.refresh = next.body.dataset.refresh; else delete document.body.dataset.refresh;
  document.body.replaceChildren(...next.body.childNodes);
  if (url !== location.href) history.pushState(null, "", url);
  $$("details").forEach((d, i) => { if (open[i]) d.open = true; });
  start();
  if (moved) { scrollTo(0, 0); const h = $("h1"); if (h) { h.tabIndex = -1; h.focus({ preventScroll: true }); } }
  else if (focus) { const el = $(`[data-f="${CSS.escape(focus)}"]`); if (el) (el.disabled ? $$("button:not([disabled])", el.parentNode)[0] || el : el).focus({ preventScroll: true }); }
}
async function send(form, button) {
  const body = new URLSearchParams(new FormData(form, button)), mine = ++visit, was = location.pathname;
  try {
    const answer = await fetch(form.action, { method: "POST", body, headers: { Accept: "text/html" } });
    const html = await answer.text();
    if (mine === visit) show(html, answer.url === form.action ? location.href : answer.url, new URL(answer.url).pathname !== was || !answer.ok);
  } catch { toast("good-runner didn\u2019t answer. Nothing may have changed. Try again."); }
}
document.addEventListener("submit", (e) => {
  const form = e.target;
  if (form.matches("[data-search]")) { e.preventDefault(); search(form); return; }
  if (form.method !== "post" || form.action.endsWith("/signout") || form.matches("[data-away]")) return;
  e.preventDefault(); send(form, e.submitter);
});
addEventListener("popstate", () => location.reload());

// Jobs start and finish by themselves, so a page showing them looks again.
let looking;
function look() {
  clearTimeout(looking);
  const every = +document.body.dataset.refresh; if (!every) return;
  looking = setTimeout(async () => {
    const busy = document.hidden || $("dialog[open]") || $(".drag") || (document.activeElement && document.activeElement.matches("input, textarea, select"));
    if (!busy) {
      const mine = visit;
      try {
        const answer = await fetch(location.href, { headers: { Accept: "text/html" } }), html = answer.ok && !answer.redirected ? await answer.text() : "";
        const next = html && $("main", new DOMParser().parseFromString(html, "text/html"));
        if (next && !$("[data-go]", next) && mine === visit && !$("dialog[open]") && !$(".drag")) {
          dress(next);
          if (next.textContent !== $("main").textContent) { const said = $("#toast").className; show(html, location.href, false); if (!said) $("#toast").className = ""; }
        }
      } catch { /* the next look may do better */ }
    }
    look();
  }, every * 1000);
}

/* Search as you type ----------------------------------------------------- */
let typing;
async function search(form) {
  const url = form.action + "?" + new URLSearchParams(new FormData(form)), mine = ++visit;
  const answer = await fetch(url, { headers: { Accept: "text/html" } });
  const next = answer.ok && $("#found", new DOMParser().parseFromString(await answer.text(), "text/html"));
  if (!next) { location.href = url; return; }
  if (mine === visit) { $("#found").replaceWith(next); history.replaceState(null, "", url); }
}
document.addEventListener("input", (e) => {
  const t = e.target;
  if (t.form && ($("[data-gated]", t.form) || t.closest("dialog"))) gate(t.form);
  if (t.form && t.form.matches("[data-search]")) { clearTimeout(typing); typing = setTimeout(() => search(t.form), t.type === "checkbox" ? 0 : 200); }
  if (t.id === "code") { const v = t.value.toUpperCase().replace(/[^A-Z0-9]/g, "").slice(0, 8); t.value = v.length > 4 ? v.slice(0, 4) + "-" + v.slice(4) : v; }
});
document.addEventListener("change", (e) => { const form = e.target.form; if (form && form.matches("[data-pick]")) location.href = form.action + "?" + new URLSearchParams(new FormData(form)); });

/* Buttons ---------------------------------------------------------------- */
async function copy(button) {
  const text = button.dataset.copy; let ok = false;
  try { await navigator.clipboard.writeText(text); ok = true; } catch {
    const t = document.createElement("textarea"); t.value = text; document.body.append(t); t.select();
    try { ok = document.execCommand("copy"); } catch { /* said below */ } t.remove();
  }
  toast(ok ? button.dataset.said : "This browser blocked copying. Select the text and copy it yourself.");
}
const invokers = "commandForElement" in HTMLButtonElement.prototype;
document.addEventListener("click", (e) => {
  const button = e.target.closest("button"); if (!button) return;
  if (button.dataset.copy) copy(button);
  else if (button.dataset.by) demo(button);
  else if (!invokers && button.hasAttribute("commandfor")) {
    const dialog = document.getElementById(button.getAttribute("commandfor"));
    if (button.getAttribute("command") === "close") dialog.close(); else dialog.showModal();
  }
});

/* The landing page's three examples -------------------------------------- */
function demo(button) {
  const li = button.closest("li"), list = li.parentNode, by = +button.dataset.by;
  if (by < 0) list.insertBefore(li, li.previousElementSibling); else list.insertBefore(li.nextElementSibling, li);
  const rows = [...list.children], [first, second] = rows;
  rows.forEach((row, i) => { $(".n", row).textContent = i + 1; const [up, down] = $$("button", row); up.disabled = i === 0; down.disabled = i === rows.length - 1; });
  $(".demo-say .next").textContent = first.dataset.name; $(".demo-say .second").textContent = second.dataset.name;
  const figure = $("#demo figure"); Object.assign($("img", figure), { src: first.dataset.img, alt: first.dataset.alt }); $("figcaption", figure).textContent = first.dataset.about;
  (button.disabled ? $("button:not([disabled])", li) : button).focus({ preventScroll: true });
}

/* The landing page's shelf: one spine is read out at a time ---------------- */
const shelf = $("#shelf");
if (shelf) {
  const read = $(".read", shelf), says = $$(".wide [data-hit]", shelf).map((hit) => hit.dataset.say);
  let at = 0;
  const pick = (i) => {
    at = Math.max(0, Math.min(says.length - 1, i));
    $$("[data-i]", shelf).forEach((spine) => spine.classList.toggle("on", +spine.dataset.i === at));
    if (read.textContent !== says[at]) read.textContent = says[at];
  };
  const over = (e) => { const hit = e.target.closest("[data-hit]"); if (hit) pick(+hit.dataset.hit); };
  shelf.addEventListener("pointerover", over); shelf.addEventListener("pointerdown", over);
  shelf.addEventListener("keydown", (e) => { const by = { ArrowLeft: -1, ArrowRight: 1 }[e.key]; if (by) { e.preventDefault(); pick(at + by); } });
  pick(+read.dataset.first);
}

/* Dragging a repo up or down the list ------------------------------------ */
function reorder(list, moved) {
  const form = $("form", moved);
  const body = new URLSearchParams({ form_token: list.dataset.token, order: $$("li", list).map((li) => li.dataset.repo).join(","), repo: moved.dataset.repo });
  const mine = ++visit;
  fetch(form.action, { method: "POST", body, headers: { Accept: "text/html" } }).then(async (answer) => { const html = await answer.text(); if (mine === visit) show(html, answer.url === form.action ? location.href : answer.url, !answer.ok); })
    .catch(() => toast("good-runner didn\u2019t answer. The order wasn\u2019t saved."));
}
document.addEventListener("keydown", (e) => {
  const grip = e.target.closest && e.target.closest(".grip"); if (!grip || (e.key !== "ArrowUp" && e.key !== "ArrowDown")) return;
  e.preventDefault();
  const button = $(`button[value="${e.key === "ArrowUp" ? "up" : "down"}"]`, grip.form); if (!button.disabled) send(grip.form, button);
});
document.addEventListener("pointerdown", (e) => {
  const grip = e.target.closest(".grip"); if (!grip || e.button) return;
  e.preventDefault(); grip.focus({ preventScroll: true });
  const li = grip.closest("li"), ol = li.parentNode; let from = e.clientY, y = from, moved = false, frame = 0;
  grip.setPointerCapture(e.pointerId); li.classList.add("drag");
  const place = () => {
    if (Math.abs(y - from) > 3) moved = true;
    // Only the neighbours move in the document: detaching the dragged row would drop its pointer capture.
    for (let prev; (prev = li.previousElementSibling) && from - y > prev.offsetHeight / 2;) { from -= prev.offsetHeight; ol.insertBefore(prev, li.nextElementSibling); }
    for (let next; (next = li.nextElementSibling) && y - from > next.offsetHeight / 2;) { from += next.offsetHeight; ol.insertBefore(next, li); }
    const low = li.previousElementSibling ? -Infinity : -12, high = li.nextElementSibling ? Infinity : 12;
    li.style.transform = `translateY(${Math.min(high, Math.max(low, y - from))}px)`;
    $$("li", ol).forEach((row, i) => { $(".n", row).textContent = i + 1; });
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
    li.classList.remove("drag"); li.style.transform = "";
    if (moved) reorder(ol, li);
  };
  grip.addEventListener("pointermove", move); grip.addEventListener("pointerup", up); grip.addEventListener("pointercancel", up);
});

function start() {
  dress(document);
  const said = $("#toast"); if (said && said.className) toast(said.textContent);
  look();
}
start();

// Signed out: on to GitHub, leaving nothing to go back to.
const go = $("[data-go]");
if (go) location.replace(go.href);
