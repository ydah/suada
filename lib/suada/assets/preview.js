import {viewer, viewport, readJSON, issue, showError} from "./viewer.js";

import {inspector} from "./inspector.js";

const overview = document.querySelector("#overview"), toggle = document.querySelector("#overview-toggle");
const error = document.querySelector("#error");
const list = overview.querySelector("ul");
const loadedGeneration = Number(document.documentElement.dataset.generation);
let generation = 0, manifest, deck, thumbnailSession;
let buttons = [];
const thumbnails = new Map();

const inspect = inspector(() => manifest, () => generation);

function setOverview(open) {
  if (open) inspect.close();
  overview.hidden = !open;
  toggle.setAttribute("aria-expanded", String(open));
  if (open) buttons[deck?.index || 0]?.focus(); else toggle.focus();
}

toggle.onclick = () => setOverview(overview.hidden);
window.addEventListener("keydown", e => {
  if (e.altKey || e.ctrlKey || e.metaKey || e.target.closest?.("input, textarea, select")) return;
  if (e.key === "Escape" && inspect.close()) return;
  if (e.key.toLowerCase() === "o" || e.key === "Escape") {
    e.preventDefault();
    setOverview(e.key === "Escape" ? false : overview.hidden);
  } else if (!overview.hidden && ["ArrowLeft","ArrowRight","ArrowUp","ArrowDown"].includes(e.key)) {
    e.preventDefault();
    const step = ["ArrowRight","ArrowDown"].includes(e.key) ? 1 : -1;
    buttons[Math.max(0, Math.min(buttons.length - 1, buttons.indexOf(document.activeElement) + step))]?.focus();
  }
});

const visibleThumbnails = new IntersectionObserver(entries => {
  for (const {target, isIntersecting} of entries) {
    if (!isIntersecting || !target.isConnected || overview.hidden) continue;
    visibleThumbnails.unobserve(target);
    const index = Number(target.dataset.index);
    const draw = viewport(target, manifest, {thumbnail: true, signal: thumbnailSession.signal});
    thumbnails.set(manifest.slides[index].key, {index, draw});
    draw(index).catch(showError);
  }
}, {root: overview});

function buildOverview() {
  const focusedKey = document.activeElement?.dataset.slideKey;
  visibleThumbnails.disconnect();
  thumbnailSession?.abort();
  thumbnailSession = new AbortController();
  thumbnails.clear();
  list.replaceChildren();
  buttons = manifest.slides.map((slide, index) => {
    const li = document.createElement("li"), button = document.createElement("button");
    const thumb = document.createElement("span");
    thumb.className = "thumbnail";
    thumb.style.aspectRatio = `${manifest.canvasWidth} / ${manifest.canvasHeight}`;
    thumb.dataset.index = index;
    thumb.inert = true;
    thumb.setAttribute("aria-hidden", "true");
    button.dataset.slideKey = slide.key;
    button.append(thumb, `${index + 1}. ${slide.key}`);
    button.onclick = () => { issue({key: slide.key}); setOverview(false); };
    li.append(button);
    list.append(li);
    visibleThumbnails.observe(thumb);
    return button;
  });
  if (!overview.hidden) (buttons.find(b => b.dataset.slideKey === focusedKey) || buttons[deck.index])?.focus();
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
  else {
    for (const key of changed.slides) {
      const thumb = thumbnails.get(key);
      if (thumb) await thumb.draw(thumb.index);
    }
  }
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
}

function displayErrors(state) {
  if (state.diagnostics?.length) {
    error.textContent = state.diagnostics.map(d => {
      const location = [d.span.file, d.span.line, d.span.column].filter(x => x != null).join(":");
      return `${d.severity}: ${d.code} ${location}\n${d.message}\nhelp: ${d.help}`;
    }).join("\n\n");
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
