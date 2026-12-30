const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)];
const ALL = Object.assign({}, ...Object.values(SCREENS)), stage = $("#stage"), pick = $("#pick");
pick.innerHTML = Object.entries(SCREENS).map(([group, screens]) => `<optgroup label="${group}">${Object.entries(screens).map(([key, [title]]) => `<option value="${key}">${title}</option>`).join("")}</optgroup>`).join("");
const now = () => (ALL[location.hash.slice(1)] ? location.hash.slice(1) : "readme");
let quiet;
function toast(words) { const el = $("#said"); el.textContent = words; el.className = "on"; clearTimeout(quiet); quiet = setTimeout(() => (el.className = ""), 3200); }
function gate(form) { const button = $("[data-gated]", form) || $("button:not([type=button])", form); if (button) button.disabled = !$$("input[required]", form).every((i) => i.type === "checkbox" ? i.checked : i.value.trim()); }
function show() {
  const key = now(), page = new DOMParser().parseFromString(PAGES[key], "text/html");
  stage.className = page.body.className; stage.replaceChildren(...page.body.childNodes);
  for (const box of $$("input[type=checkbox][required]", stage)) gate(box.form);
  pick.value = key; document.title = ALL[key][0] + ", donate badge mock"; scrollTo(0, 0);
}
function follow(path, sends) {
  const to = ALL[now()][1], next = (sends && to.send) || to[path] || ANYWHERE[path];
  if (next) location.hash = next; else toast(path + " isn't part of this mock");
}
addEventListener("hashchange", show);
pick.addEventListener("change", () => (location.hash = pick.value));
stage.addEventListener("input", (e) => e.target.form && gate(e.target.form));
stage.addEventListener("submit", (e) => { e.preventDefault(); $$("dialog[open]").forEach((d) => d.close()); follow(new URL(e.target.getAttribute("action"), "https://goodrunner.dev").pathname, e.target.matches("[data-away]")); });
document.addEventListener("click", (e) => {
  const step = e.target.closest("[data-step]"), copy = e.target.closest("[data-copy]"), link = e.target.closest("#stage a");
  if (step) { const keys = Object.keys(ALL); location.hash = keys[(keys.indexOf(now()) + +step.dataset.step + keys.length) % keys.length]; }
  else if (copy) { navigator.clipboard.writeText(copy.dataset.copy).then(() => toast(copy.dataset.said), () => toast("This browser blocked copying")); }
  else if (link) {
    const href = link.getAttribute("href"); e.preventDefault();
    if (href.startsWith("#")) { $(href, stage).scrollIntoView(); return; }
    if (link.dataset.to) location.hash = link.dataset.to; else follow(href.startsWith("/") ? href.split("?")[0] : href);
  }
});
show();
