import {viewer, readJSON, issue, showError} from "./viewer.js";

const gen = Number(document.documentElement.dataset.generation);
const error = document.querySelector("#error");
async function watch() {
  let state = await readJSON("/__suada/status");
  for (;;) {
    if (state.gen !== gen) { location.reload(); return; }
    error.textContent = state.error || "";
    error.hidden = !state.error;
    const res = await fetch(`/__suada/wait?gen=${gen}&rev=${state.revision}`);
    if (res.status === 204) continue;
    if (!res.ok) throw new Error("Preview connection lost");
    state = await res.json();
  }
}
async function connect() {
  for (;;) {
    try { await watch(); return; }
    catch (e) { showError(e); await new Promise(resolve => setTimeout(resolve, 500)); }
  }
}
async function start() {
  if (!gen) return;
  const manifest = await readJSON("manifest.json");
  const overview = document.querySelector("#overview"), toggle = document.querySelector("#overview-toggle");
  const buttons = manifest.slides.map((slide, index) => {
    const li = document.createElement("li"), b = document.createElement("button");
    b.textContent = `${index + 1}. ${slide.key}`;
    b.onclick = () => { issue({index}); setOverview(false); };
    li.append(b);
    overview.querySelector("ul").append(li);
    return b;
  });
  let current;
  function setOverview(open) {
    overview.hidden = !open;
    toggle.setAttribute("aria-expanded", String(open));
    if (open) buttons[current?.index || 0]?.focus(); else toggle.focus();
  }
  toggle.onclick = () => setOverview(overview.hidden);
  window.addEventListener("keydown", e => {
    if (e.altKey || e.ctrlKey || e.metaKey) return;
    if (e.key.toLowerCase() === "o" || e.key === "Escape") {
      e.preventDefault();
      setOverview(e.key === "Escape" ? false : overview.hidden);
    } else if (!overview.hidden && ["ArrowLeft","ArrowRight","ArrowUp","ArrowDown"].includes(e.key)) {
      e.preventDefault();
      const step = ["ArrowRight","ArrowDown"].includes(e.key) ? 1 : -1;
      buttons[Math.max(0, Math.min(buttons.length-1, buttons.indexOf(document.activeElement)+step))]?.focus();
    }
  });
  current = await viewer(manifest);
}
connect();
start().catch(showError);
