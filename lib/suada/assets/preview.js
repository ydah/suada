import {viewer, slideGrid, readJSON, issue, showError} from "./viewer.js";

import {inspector} from "./inspector.js";

const overview = document.querySelector("#overview"), toggle = document.querySelector("#overview-toggle");
const error = document.querySelector("#error");
const loadedGeneration = Number(document.documentElement.dataset.generation);
let generation = 0, manifest, deck, grid;

const inspect = inspector(() => manifest, () => generation);

function setOverview(open) {
  if (open) inspect.close();
  overview.hidden = !open;
  toggle.setAttribute("aria-expanded", String(open));
  if (open) grid?.buttons[deck.index]?.focus(); else toggle.focus();
}

toggle.onclick = () => setOverview(overview.hidden);
window.addEventListener("keydown", e => {
  if (e.altKey || e.ctrlKey || e.metaKey || e.target.closest?.("input, textarea, select")) return;
  if (e.key === "Escape" && inspect.close()) return;
  if (e.key.toLowerCase() === "o" || e.key === "Escape") {
    e.preventDefault();
    setOverview(e.key === "Escape" ? false : overview.hidden);
  } else if (e.key.toLowerCase() === "f" && !e.repeat) {
    (document.fullscreenElement ? document.exitFullscreen() : document.documentElement.requestFullscreen()).catch(showError);
  } else if (!overview.hidden) grid?.move(e);
});

function buildOverview() {
  const focusedKey = document.activeElement?.dataset.slideKey;
  grid?.close();
  grid = slideGrid(overview, manifest, slide => { issue({key: slide.key}); setOverview(false); });
  if (!overview.hidden) (grid.buttons.find(b => b.dataset.slideKey === focusedKey) || grid.buttons[deck.index])?.focus();
}

document.querySelector("#stage").addEventListener("click", async e => {
  if (!e.altKey) return;
  const source = e.composedPath().find(node => node.dataset?.suadaLine);
  if (!source) return;
  e.preventDefault();
  e.stopPropagation();
  try {
    const res = await fetch("/__suada/source", {
      method: "POST", body: new URLSearchParams({line: source.dataset.suadaLine,
        key: source.closest(".suada-slide").dataset.slideKey, gen: generation})
    });
    if (!res.ok) throw new Error(await res.text() || "Could not open this line in the editor.");
  } catch (err) { showError(err); }
}, true);

async function update(state) {
  let base = document.querySelector("base");
  if (!base) document.head.prepend(base = document.createElement("base"));
  base.href = `/__suada/gen/${state.gen}/`;
  const changed = state.gen === generation + 1 ? state.changed : null;
  const steps = state.changed?.steps || {};
  const structural = !deck || !changed || changed.manifest || JSON.stringify(steps) !== JSON.stringify(manifest.stepNames);
  const next = structural ? await readJSON("manifest.json") : null;
  if (next) next.stepNames = steps;
  if (!deck) {
    manifest = next;
    deck = await viewer(manifest);
  } else {
    if (next && JSON.stringify(next.plugins || []) !== JSON.stringify(manifest.plugins || [])) {
      location.reload();
      return;
    }
    await deck.update(next, changed?.slides || []);
  }
  if (structural) buildOverview();
  else await grid.redraw(changed.slides);
  if (!changed || changed.css) {
    const url = new URL("suada.css", base.href).href;
    for (const host of document.querySelectorAll(".suada-host")) {
      const link = host.shadowRoot.querySelector('link[rel="stylesheet"]');
      if (link.href !== url) link.href = url;
    }
  }
  generation = state.gen;
  document.documentElement.dataset.generation = String(generation);
  inspect.refresh();
  const edited = changed?.edited || [];
  if (edited.length && !edited.some(edit => edit.key === manifest.slides[deck.index].key)) issue(edited[0]);
}

async function openReported(file, line) {
  const res = await fetch("/__suada/source", {method: "POST", body: new URLSearchParams({file, line})}).catch(() => null);
  if (res?.ok) return;
  const reason = await res?.text() || "Could not open this line in the editor.";
  if (!error.textContent.endsWith(reason)) error.append(`\n\n${reason}`);
}

function displayErrors(state) {
  if (state.diagnostics?.length) {
    error.replaceChildren(...state.diagnostics.flatMap((d, i) => {
      const {file, line, column} = d.span;
      const button = document.createElement("button");
      button.textContent = [file, line, column].filter(x => x != null).join(":");
      button.title = "Open in the editor";
      button.onclick = () => openReported(file, line ?? 1);
      return [`${i ? "\n\n" : ""}${d.severity}: ${d.code} `, file ? button : "", `\n${d.message}\nhelp: ${d.help}`];
    }));
  } else error.textContent = state.error || "";
  error.hidden = !error.textContent;
}

async function watch() {
  let state = await readJSON("/__suada/status");
  for (;;) {
    if (state.runtime_generation > loadedGeneration) {
      if (location.pathname.startsWith("/__suada/gen/")) location.replace("/" + location.hash);
      else location.reload();
      return;
    }
    if (state.gen !== generation) await update(state);
    displayErrors(state);
    const res = await fetch(`/__suada/wait?gen=${generation}&rev=${state.revision}`);
    if (res.status === 204) continue;
    if (!res.ok) throw new Error("Preview connection lost");
    state = await res.json();
  }
}

for (;;) {
  try { await watch(); break; }
  catch (e) { showError(e); await new Promise(resolve => setTimeout(resolve, 500)); }
}
