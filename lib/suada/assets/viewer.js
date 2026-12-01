import {settle, transition} from "./motion.js";

export async function readJSON(path) {
  const response = await fetch(path);
  if (!response.ok) throw new Error(`Cannot load ${path} (${response.status})`);
  return response.json();
}

function positionFromHash() {
  const [key, step = "1"] = location.hash.slice(1).split("/");
  try { return {key: decodeURIComponent(key), step: Number(step)}; } catch { return {}; }
}

export function installLanguage(manifest) {
  document.documentElement.lang = manifest.lang || "en";
  if (manifest.title) document.title = manifest.title;
}

const fragments = new WeakMap();

function loadSteps(manifest, slide) {
  if (!fragments.has(manifest)) fragments.set(manifest, new Map());
  const cache = fragments.get(manifest);
  if (!cache.has(slide.src)) {
    cache.set(slide.src, fetch(slide.src).then(async response => {
      if (!response.ok) throw new Error(`Cannot load ${slide.src} (${response.status})`);
      const template = document.createElement("template");
      template.innerHTML = await response.text();
      return template.content.children;
    }).catch(error => { cache.delete(slide.src); throw error; }));
  }
  return cache.get(slide.src);
}

export function viewport(stage, manifest) {
  const width = manifest.canvasWidth, height = manifest.canvasHeight;
  const host = document.createElement("div");
  host.className = "suada-host";
  Object.assign(host.style, {
    position: "absolute", width: `${width}px`, height: `${height}px`,
    left: "50%", top: "50%", transformOrigin: "center"
  });
  const root = host.attachShadow({mode: "open"});
  const sheet = document.createElement("link");
  sheet.rel = "stylesheet";
  sheet.href = "suada.css";
  const frame = document.createElement("div");
  frame.className = "suada-frame";
  Object.assign(frame.style, {position: "absolute", inset: "0"});
  const styled = new Promise(resolve => { sheet.onload = sheet.onerror = resolve; });
  root.append(sheet, frame);
  let scale = 1;
  const resize = () => {
    scale = Math.min(stage.clientWidth / width, stage.clientHeight / height) || 1;
    host.style.transform = `translate(-50%, -50%) scale(${scale})`;
  };
  new ResizeObserver(resize).observe(stage);
  stage.replaceChildren(host);
  let serial = 0;
  return async function show(index, step = 1, direction = 0) {
    const request = ++serial;
    settle(frame);
    const slide = manifest.slides[index];
    if (!slide) { host.hidden = true; return false; }
    const [sections] = await Promise.all([loadSteps(manifest, slide), styled]);
    if (request !== serial) return false;
    const section = sections[step - 1];
    if (!section) throw new Error(`Missing step ${step} in slide '${slide.key}'`);
    host.hidden = false;
    host.dataset.slideKey = slide.key;
    resize();
    const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)").matches;
    transition(frame, frame.lastElementChild, section.cloneNode(true), {scale, direction, reducedMotion, sections}).catch(showError);
    const roots = window.__suadaShadowRoots ||= [];
    if (!roots.includes(root)) roots.push(root);
    window.dispatchEvent(new CustomEvent("suada:shadow-mounted", {detail: {root, key: slide.key, index, step, steps: slide.steps}}));
    return true;
  };
}

export function adjacent(slides, position, direction, skip) {
  let {index, step} = position;
  step += direction;
  if (step > 0 && step <= slides[index]?.steps) return {index, step};
  for (index += direction; slides[index]; index += direction) {
    if (!skip || !slides[index].skip) return {index, step: direction > 0 ? 1 : slides[index].steps};
  }
}

export async function viewer(manifest, {skip = false, auto = true} = {}) {
  installLanguage(manifest);
  const draw = viewport(document.querySelector("#stage"), manifest);
  const slides = manifest.slides;
  if (!slides.length) throw new Error("This deck has no slides.");
  const visible = slides.flatMap((slide, index) => !skip || !slide.skip ? [index] : []);
  if (!visible.length) throw new Error("Every slide is skipped. Clear skip on a slide to present it.");
  let current = {index: -1, step: 0}, requested = current;
  let timer, serial = 0;
  async function navigate(to, syncDirection) {
    clearTimeout(timer);
    const direction = to === "next" ? 1 : to === "prev" ? -1 : syncDirection || 0;
    let target;
    if (to === "first") target = {index: visible[0], step: 1};
    else if (to === "last") target = {index: visible.at(-1), step: slides[visible.at(-1)].steps};
    else if (to === "next" || to === "prev") target = adjacent(slides, requested, to === "next" ? 1 : -1, skip);
    else {
      const index = typeof to?.key === "string" ? slides.findIndex(s => s.key === to.key) : to?.index;
      if (Number.isInteger(index) && slides[index]) {
        const step = Number.isInteger(to.step) ? Math.max(1, Math.min(to.step, slides[index].steps)) : 1;
        target = {index, step};
      }
    }
    if (!target || (target.index === requested.index && target.step === requested.step)) return;
    const request = ++serial;
    requested = target;
    const {index} = target;
    if (direction < 0 && to === "prev") {
      const sections = await loadSteps(manifest, slides[index]);
      if (request !== serial) return;
      while (target.step > 1 && sections[target.step - 1].hasAttribute("data-auto")) target.step--;
    }
    const neighbor = direction ? adjacent(slides, current, direction, skip) : null;
    const motion = direction && neighbor?.index === index && neighbor.step === target.step ? direction : 0;
    try {
      if (!await draw(index, target.step, motion) || request !== serial) return;
    } catch (error) {
      if (requested === target) requested = current;
      throw error;
    }
    const previousIndex = current.index, previousStep = current.step;
    current = target;
    const {step} = current;
    const {key, steps} = slides[index];
    const url = new URL(location.href);
    url.hash = encodeURIComponent(key) + (step === 1 ? "" : `/${step}`);
    history.replaceState(null, "", url);
    const count = document.querySelector("#position");
    if (count) count.textContent = `${index + 1} / ${slides.length}` + (steps > 1 ? ` · Step ${step} / ${steps}` : "");
    const detail = {key, index, total: slides.length, previousIndex, step, steps, previousStep, direction: motion};
    if (index !== previousIndex) window.dispatchEvent(new CustomEvent("suada:slidechange", {detail}));
    window.dispatchEvent(new CustomEvent("suada:stepchange", {detail}));
    if (auto && direction >= 0 && step < steps) {
      const sections = await loadSteps(manifest, slides[index]);
      const delay = sections[step]?.dataset.auto;
      if (request === serial && delay !== undefined) timer = setTimeout(() => issue("next"), Number(delay));
    }
  }
  window.addEventListener("suada:navigate", e => navigate(e.detail?.to, e.detail?.direction).catch(showError));
  window.addEventListener("hashchange", () => issue(positionFromHash()));
  const keys = {ArrowRight: "next", PageDown: "next", ArrowLeft: "prev", PageUp: "prev", Home: "first", End: "last"};
  window.addEventListener("keydown", e => {
    if (e.defaultPrevented || e.altKey || e.ctrlKey || e.metaKey || !keys[e.key]) return;
    e.preventDefault();
    issue(keys[e.key]);
  });
  document.querySelectorAll("[data-to]").forEach(b => b.addEventListener("click", () => issue(b.dataset.to)));
  const initial = positionFromHash();
  await navigate(slides.some(s => s.key === initial.key) ? initial : "first");
  return {get index() { return current.index; }, get step() { return current.step; }};
}

export function issue(to, direction = 0) {
  window.dispatchEvent(new CustomEvent("suada:navigate", {detail: {to, direction}}));
}

export function showError(error) {
  const box = document.querySelector("#error");
  if (box) { box.textContent = error.message || String(error); box.hidden = false; }
}
