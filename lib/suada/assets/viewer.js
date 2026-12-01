export async function readJSON(path) {
  const response = await fetch(path);
  if (!response.ok) throw new Error(`Cannot load ${path} (${response.status})`);
  return response.json();
}

export function keyFromHash() {
  try { return decodeURIComponent(location.hash.slice(1)); } catch { return ""; }
}

export function installLanguage(manifest) {
  document.documentElement.lang = manifest.lang || "en";
  if (manifest.title) document.title = manifest.title;
}

export function viewport(stage, manifest) {
  const width = manifest.canvasWidth, height = manifest.canvasHeight;
  const host = document.createElement("div");
  host.className = "suada-host";
  Object.assign(host.style, {
    position: "absolute", width: `${width}px`, height: `${height}px`,
    left: "50%", top: "50%", transformOrigin: "center"
  });
  const root = host.attachShadow({ mode: "open" });
  const sheet = document.createElement("link");
  sheet.rel = "stylesheet";
  sheet.href = "suada.css";
  root.append(sheet);
  const resize = () => {
    host.style.transform = `translate(-50%, -50%) scale(${Math.min(stage.clientWidth / width, stage.clientHeight / height)})`;
  };
  const observer = new ResizeObserver(resize);
  observer.observe(stage);
  stage.replaceChildren(host);
  let serial = 0;
  return async function show(index) {
    const request = ++serial;
    const slide = manifest.slides[index];
    if (!slide) { host.hidden = true; return false; }
    const response = await fetch(slide.src);
    if (!response.ok) throw new Error(`Cannot load ${slide.src} (${response.status})`);
    const template = document.createElement("template");
    template.innerHTML = await response.text();
    if (request !== serial) return false;
    host.hidden = false;
    host.dataset.slideKey = slide.key;
    root.replaceChildren(sheet, template.content);
    resize();
    const roots = window.__suadaShadowRoots ||= [];
    if (!roots.includes(root)) roots.push(root);
    window.dispatchEvent(new CustomEvent("suada:shadow-mounted", {detail: {root, key: slide.key, index}}));
    return true;
  };
}

export async function viewer(manifest, {skip = false} = {}) {
  installLanguage(manifest);
  const draw = viewport(document.querySelector("#stage"), manifest);
  const slides = manifest.slides;
  if (!slides.length) throw new Error("This deck has no slides.");
  if (skip && slides.every(slide => slide.skip)) throw new Error("Every slide is skipped. Clear skip on a slide to present it.");
  let index = -1, requested = -1;
  const byKey = key => slides.findIndex(s => s.key === key);
  const reachable = (start, step) => {
    for (let i = start; i >= 0 && i < slides.length; i += step) {
      if (!skip || !slides[i].skip) return i;
    }
    return requested;
  };
  async function navigate(to) {
    let target;
    if (to === "first") target = reachable(0, 1);
    else if (to === "last") target = reachable(slides.length - 1, -1);
    else if (to === "next") target = reachable(requested + 1, 1);
    else if (to === "prev") target = reachable(requested - 1, -1);
    else if (typeof to?.key === "string") target = byKey(to.key);
    else target = to?.index;
    if (!Number.isInteger(target) || !slides[target] || target === requested) return;
    requested = target;
    if (!await draw(target)) return;
    const previousIndex = index;
    index = target;
    const key = slides[target].key;
    const url = new URL(location.href);
    url.hash = encodeURIComponent(key);
    history.replaceState(null, "", url);
    const count = document.querySelector("#position");
    if (count) count.textContent = `${index + 1} / ${slides.length}`;
    window.dispatchEvent(new CustomEvent("suada:slidechange", {detail: {key, index, total: slides.length, previousIndex}}));
  }
  window.addEventListener("suada:navigate", e => navigate(e.detail?.to).catch(showError));
  window.addEventListener("hashchange", () => issue({key: keyFromHash()}));
  const keys = {ArrowRight: "next", PageDown: "next", ArrowLeft: "prev", PageUp: "prev", Home: "first", End: "last"};
  window.addEventListener("keydown", e => {
    if (e.defaultPrevented || e.altKey || e.ctrlKey || e.metaKey || !keys[e.key]) return;
    e.preventDefault();
    issue(keys[e.key]);
  });
  document.querySelectorAll("[data-to]").forEach(b => b.addEventListener("click", () => issue(b.dataset.to)));
  await navigate(byKey(keyFromHash()) >= 0 ? {key: keyFromHash()} : "first");
  return {get index() { return index; }};
}

export function issue(to) {
  window.dispatchEvent(new CustomEvent("suada:navigate", {detail: {to}}));
}

export function showError(error) {
  const box = document.querySelector("#error");
  if (box) { box.textContent = error.message || String(error); box.hidden = false; }
}
