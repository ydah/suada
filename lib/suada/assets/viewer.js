import {decorate, settle, seek, transition} from "./motion.js";

export async function readJSON(path) {
  const response = await fetch(path);
  if (!response.ok) throw new Error(`Cannot load ${path} (${response.status})`);
  return response.json();
}

function positionFromHash(manifest) {
  const [key, step = "1"] = location.hash.slice(1).split("/");
  let slide;
  try { slide = decodeURIComponent(key); } catch { return {}; }
  if (step.startsWith("@")) {
    const number = manifest.stepNames?.[slide]?.[step.slice(1)];
    if (!Number.isInteger(number)) throw new Error(`Unknown step ${step} on slide '${slide}'`);
    return {key: slide, step: number};
  }
  return {key: slide, step: Number(step)};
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
    const html = slide.html === undefined ? fetch(slide.src).then(response => {
      if (!response.ok) throw new Error(`Cannot load ${slide.src} (${response.status})`);
      return response.text();
    }) : Promise.resolve(slide.html);
    cache.set(slide.src, html.then(text => {
      const template = document.createElement("template");
      template.innerHTML = text;
      if (manifest.assets) {
        for (const section of template.content.children) {
          const url = /^url\("([^"]+)"\)$/.exec(section.style.backgroundImage)?.[1];
          if (url && manifest.assets[url]) section.style.backgroundImage = `url("${manifest.assets[url]}")`;
        }
        for (const attr of ["src", "poster", "data-poster"]) {
          for (const item of template.content.querySelectorAll(`[${attr}]`)) {
            const uri = manifest.assets[item.getAttribute(attr)];
            if (uri) item.setAttribute(attr, uri);
          }
        }
      }
      return template.content.children;
    }).catch(error => { cache.delete(slide.src); throw error; }));
  }
  return cache.get(slide.src);
}

// Fetch the next slide and its images while the current one is on screen.
async function preload(manifest, slide) {
  for (const section of await loadSteps(manifest, slide)) {
    const background = /^url\("([^"]+)"\)$/.exec(section.style.backgroundImage)?.[1];
    const images = Array.from(section.querySelectorAll("img[src]"), image => image.getAttribute("src"));
    for (const src of background ? [background, ...images] : images) new Image().src = src;
  }
}

// Chrome resolves font names in a shadow tree against font faces registered on the document.
function keepFontFaces(sheet) {
  for (let i = sheet.cssRules.length - 1; i >= 0; i--) {
    const rule = sheet.cssRules[i];
    if (rule instanceof CSSFontFaceRule || (rule instanceof CSSGroupingRule && keepFontFaces(rule))) continue;
    sheet.deleteRule(i);
  }
  return sheet.cssRules.length;
}

let registeredFonts;
function registerFonts(sheet, manifest) {
  const fonts = new CSSStyleSheet({baseURL: sheet.href});
  fonts.replaceSync(manifest.cssText || Array.from(sheet.sheet.cssRules, rule => rule.cssText).join("\n"));
  const sheets = document.adoptedStyleSheets.filter(item => item !== registeredFonts);
  registeredFonts = keepFontFaces(fonts) ? fonts : null;
  if (registeredFonts) sheets.push(registeredFonts);
  document.adoptedStyleSheets = sheets;
}

export function viewport(stage, manifest, {thumbnail = false, playMedia = false, signal, customTransitions, slideControls} = {}) {
  const host = document.createElement("div");
  host.className = "suada-host";
  Object.assign(host.style, {
    position: "absolute",
    left: "50%", top: "50%", transformOrigin: "center"
  });
  const root = host.attachShadow({mode: "open"});
  const sheet = document.createElement("link");
  sheet.rel = "stylesheet";
  sheet.href = manifest.css || new URL("suada.css", document.baseURI);
  const frame = document.createElement("div");
  frame.className = "suada-frame";
  Object.assign(frame.style, {position: "absolute", inset: "0"});
  const styled = new Promise(resolve => { sheet.onload = sheet.onerror = resolve; });
  root.append(sheet, frame);
  root.addEventListener("click", event => {
    const link = event.target.closest?.("a[data-footnote-ref], a[data-footnote-backref]");
    if (!link) return;
    event.preventDefault();
    link.closest(".suada-slide")?.querySelector(`#${CSS.escape(link.hash.slice(1))}`)?.focus();
  });
  root.addEventListener("keydown", event => {
    const activate = event.code === "Space" || event.key === "Enter";
    if (event.target.closest?.("audio, video") || (activate && event.target.closest?.("button"))) event.stopPropagation();
  });
  let scale = 1;
  sheet.addEventListener("load", () => {
    if (!thumbnail) registerFonts(sheet, manifest);
    settle(frame);
    const section = frame.lastElementChild;
    if (section) decorate(section, {scale}).catch(showError);
  });
  const resize = () => {
    const width = manifest.canvasWidth, height = manifest.canvasHeight;
    host.style.width = `${width}px`;
    host.style.height = `${height}px`;
    scale = Math.min(stage.clientWidth / width, stage.clientHeight / height) || 1;
    host.style.transform = `translate(-50%, -50%) scale(${scale})`;
  };
  const observer = new ResizeObserver(resize);
  observer.observe(stage);
  signal?.addEventListener("abort", () => observer.disconnect(), {once: true});
  stage.replaceChildren(host);
  let serial = 0;
  async function show(index, step = 1, direction = 0, {currentTime} = {}) {
    const request = ++serial;
    settle(frame);
    const slide = manifest.slides[index];
    if (!slide) {
      frame.querySelectorAll("video, audio").forEach(media => media.pause());
      host.hidden = true;
      return false;
    }
    const [sections] = await Promise.all([loadSteps(manifest, slide), styled]);
    if (request !== serial || signal?.aborted) return false;
    const section = sections[step - 1];
    if (!section) throw new Error(`Missing step ${step} in slide '${slide.key}'`);
    host.hidden = false;
    host.dataset.slideKey = slide.key;
    resize();
    const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)").matches;
    frame.querySelectorAll("video, audio").forEach(media => media.pause());
    const next = section.cloneNode(true);
    slideControls?.mount(currentTime === undefined ? next : null);
    const mounted = transition(frame, frame.lastElementChild, next, {scale, direction, reducedMotion, sections, currentTime, customTransitions});
    if (currentTime === undefined) mounted.catch(showError);
    else await mounted;
    if (!thumbnail && currentTime === undefined) {
      for (const track of next.querySelectorAll("track[kind='captions']")) {
        const media = track.parentElement;
        const toggle = document.createElement("button");
        toggle.type = "button";
        toggle.textContent = "Captions · " + track.srclang;
        const text = document.createElement("output");
        text.setAttribute("aria-live", "polite");
        const render = () => {
          const enabled = track.track.mode !== "disabled";
          toggle.setAttribute("aria-pressed", String(enabled));
          text.textContent = enabled && media.tagName === "AUDIO"
            ? Array.from(track.track.activeCues || [], cue => cue.text).join(" ") : "";
        };
        toggle.onclick = () => {
          track.track.mode = track.track.mode === "disabled" ? "showing" : "disabled";
          render();
        };
        media.textTracks.onchange = track.track.oncuechange = render;
        media.after(toggle, text);
        render();
      }
    }
    if (playMedia && currentTime === undefined) next.querySelectorAll("video[data-play], audio[data-play]").forEach(media => {
      media.play().catch(() => {});
    });
    if (thumbnail) return true;
    const roots = window.__suadaShadowRoots ||= [];
    if (!roots.includes(root)) roots.push(root);
    window.dispatchEvent(new CustomEvent("suada:shadow-mounted", {detail: {root, key: slide.key, index, step, steps: slide.steps}}));
    return true;
  }
  show.seek = milliseconds => seek(frame, milliseconds);
  return show;
}

export function adjacent(slides, position, direction, skip) {
  let {index, step} = position;
  step += direction;
  if (step > 0 && step <= slides[index]?.steps) return {index, step};
  for (index += direction; slides[index]; index += direction) {
    if (!skip || !slides[index].skip) return {index, step: direction > 0 ? 1 : slides[index].steps};
  }
}

export function slideGrid(container, manifest, select, {titles = false} = {}) {
  const session = new AbortController(), drawn = new Map();
  const observer = new IntersectionObserver(entries => {
    for (const {target, isIntersecting} of entries) {
      if (!isIntersecting || !target.isConnected) continue;
      observer.unobserve(target);
      const index = Number(target.dataset.index);
      const slide = manifest.slides[index];
      const draw = viewport(target, manifest, {thumbnail: true, signal: session.signal});
      drawn.set(slide.key, () => draw(index));
      draw(index).then(() => {
        const title = titles && target.firstChild.shadowRoot.querySelector(".slot-title")?.textContent.trim();
        if (title) target.nextSibling.textContent = `${index + 1}. ${title}`;
      }).catch(showError);
    }
  }, {root: container});
  const buttons = manifest.slides.map((slide, index) => {
    const button = document.createElement("button"), thumb = document.createElement("span");
    thumb.className = "thumbnail";
    thumb.style.aspectRatio = `${manifest.canvasWidth} / ${manifest.canvasHeight}`;
    thumb.dataset.index = index;
    thumb.inert = true;
    thumb.setAttribute("aria-hidden", "true");
    button.type = "button";
    button.dataset.slideKey = slide.key;
    button.append(thumb, `${index + 1}. ${slide.key}`);
    button.onclick = () => select(slide);
    observer.observe(thumb);
    return button;
  });
  container.querySelector("ul").replaceChildren(...buttons.flatMap((button, index) => {
    const item = document.createElement("li");
    item.append(button);
    const section = manifest.sections?.find(entry => entry.start === index);
    if (!section) return [item];
    const row = document.createElement("li"), heading = document.createElement("h2");
    row.style.gridColumn = "1 / -1";
    heading.style.cssText = "margin: .5rem 0 0; font-size: 1.1rem";
    heading.textContent = section.name;
    row.append(heading);
    return [row, item];
  }));
  return {
    buttons,
    async redraw(keys) { for (const key of keys) await drawn.get(key)?.(); },
    move(event) {
      const offset = {ArrowLeft: -1, ArrowRight: 1, ArrowUp: -1, ArrowDown: 1}[event.key];
      if (!offset) return;
      event.preventDefault();
      const current = document.activeElement, index = buttons.indexOf(current);
      if (event.key === "ArrowLeft" || event.key === "ArrowRight") return buttons[index + offset]?.focus();
      // A section can end in the middle of a row, so go to the nearest slide of the next row.
      const beyond = buttons.filter(button => (button.offsetTop - current.offsetTop) * offset > 0);
      const top = beyond.at(offset > 0 ? 0 : -1)?.offsetTop, distance = button => Math.abs(button.offsetLeft - current.offsetLeft);
      beyond.filter(button => button.offsetTop === top).reduce((a, b) => a && distance(a) <= distance(b) ? a : b, null)?.focus();
    },
    close() {
      observer.disconnect();
      session.abort();
    }
  };
}

function clockText(seconds) {
  const pad = n => String(n).padStart(2, "0");
  return pad(Math.floor(seconds / 60)) + ":" + pad(seconds % 60);
}

function mountCountdown(button) {
  const duration = Number(button.dataset.seconds) * 1000;
  let remaining = duration, deadline = null, tick;
  function render() {
    clearTimeout(tick);
    if (deadline !== null) {
      remaining = Math.max(0, deadline - performance.now());
      if (!remaining) deadline = null;
    }
    const time = clockText(Math.ceil(remaining / 1000));
    button.textContent = time;
    button.style.setProperty("--remaining", remaining / duration);
    button.toggleAttribute("data-finished", !remaining);
    button.setAttribute("aria-label", "Countdown " + time);
    button.setAttribute("aria-pressed", String(deadline !== null));
    if (deadline !== null) tick = setTimeout(render, remaining % 1000 || 1000);
  }
  button.disabled = false;
  button.title = "Start or pause countdown";
  button.onclick = () => {
    if (deadline === null) deadline = performance.now() + (remaining || duration);
    else {
      remaining = Math.max(0, deadline - performance.now());
      deadline = null;
    }
    render();
  };
  render();
  return () => clearTimeout(tick);
}

function mountReveal(button) {
  const answer = button.nextElementSibling;
  const show = expanded => {
    button.setAttribute("aria-expanded", String(expanded));
    button.textContent = expanded ? "Hide answer" : "Show answer";
    answer.hidden = !expanded;
  };
  button.hidden = false;
  button.onclick = () => show(answer.hidden);
  show(false);
}

function mountPicker(button) {
  const items = [...button.previousElementSibling.children];
  let current;
  button.hidden = false;
  button.onclick = () => {
    const choices = items.filter(item => item !== current);
    current?.removeAttribute("aria-current");
    current = choices[Math.floor(Math.random() * choices.length)];
    current.setAttribute("aria-current", "true");
    button.setAttribute("aria-label", "Pick one. Selected: " + current.textContent.trim());
  };
}

function liveControls() {
  let buttons = [], elapsed = 0, started = null, tick;
  let countdowns = [];
  function render() {
    clearTimeout(tick);
    if (!buttons.length) return;
    const ms = elapsed + (started === null ? 0 : performance.now() - started);
    const time = clockText(Math.floor(ms / 1000));
    for (const button of buttons) {
      button.textContent = time;
      button.setAttribute("aria-label", "Stopwatch " + time);
      button.setAttribute("aria-pressed", String(started !== null));
    }
    if (started !== null) tick = setTimeout(render, 1000 - ms % 1000);
  }
  function toggle() {
    if (!buttons.length) return;
    if (started === null) started = performance.now();
    else {
      elapsed += performance.now() - started;
      started = null;
    }
    render();
  }
  function mount(section) {
    countdowns.forEach(stop => stop());
    countdowns = [];
    for (const button of section?.querySelectorAll('[data-suada-style="interactive"] > button') || []) {
      switch (button.parentElement.dataset.component) {
        case "countdown": countdowns.push(mountCountdown(button)); break;
        case "reveal": mountReveal(button); break;
        case "picker": mountPicker(button); break;
      }
    }
    buttons = section?.querySelectorAll('[data-component="stopwatch"][data-suada-style] > button') || [];
    for (const button of buttons) {
      button.disabled = false;
      button.setAttribute("aria-keyshortcuts", "T");
      button.title = "Start or pause stopwatch (T)";
      button.onclick = toggle;
    }
    render();
  }
  return {mount, toggleStopwatch: toggle};
}

function swipes(stage) {
  let start = null;
  // Let the page scroll and zoom, but keep horizontal drags away from the browser's history gesture.
  stage.style.touchAction = "pan-y pinch-zoom";
  const claimed = node => node.matches?.("#ink, a, button, input, audio, video") ||
    (node.scrollWidth > node.clientWidth && /auto|scroll/.test(getComputedStyle(node).overflowX));
  stage.addEventListener("touchstart", event => {
    const [touch] = event.touches, path = event.composedPath();
    start = event.touches.length === 1 && !path.slice(0, path.indexOf(stage)).some(node => node instanceof Element && claimed(node))
      ? {x: touch.clientX, y: touch.clientY} : null;
  }, {passive: true});
  stage.addEventListener("touchcancel", () => { start = null; });
  stage.addEventListener("touchend", event => {
    if (!start) return;
    const [touch] = event.changedTouches;
    const x = touch.clientX - start.x, y = touch.clientY - start.y;
    start = null;
    if (Math.abs(x) > 50 && Math.abs(x) > 2 * Math.abs(y) && !(visualViewport?.scale > 1.01)) issue(x < 0 ? "next" : "prev");
  });
}

export async function viewer(manifest, {skip = false, auto = true, playMedia = true, controls = true, initialPosition, command} = {}) {
  const embedded = document.getElementById("suada-steps");
  const stepsURL = document.querySelector('link[rel="suada-steps"]');
  if (embedded) manifest.stepNames = JSON.parse(embedded.textContent);
  else if (stepsURL) manifest.stepNames = await readJSON(stepsURL.href);
  installLanguage(manifest);
  const customTransitions = new Map();
  const slideControls = liveControls();
  const draw = viewport(document.querySelector("#stage"), manifest, {playMedia, customTransitions, slideControls});
  let slides = manifest.slides;
  if (!slides.length) throw new Error("This deck has no slides.");
  const visibleIndices = () => slides.flatMap((slide, index) => !skip || !slide.skip ? [index] : []);
  let visible = visibleIndices();
  if (!visible.length) throw new Error("Every slide is skipped. Clear skip on a slide to present it.");
  let current = {index: -1, step: 0}, requested = current;
  let timer, serial = 0;
  async function navigate(to, syncDirection, force = false) {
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
    if (!target || (!force && target.index === requested.index && target.step === requested.step)) return;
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
    const name = Object.keys(manifest.stepNames?.[key] || {}).find(n => manifest.stepNames[key][n] === step);
    url.hash = encodeURIComponent(key) + (name ? `/@${name}` : step === 1 ? "" : `/${step}`);
    history.replaceState(null, "", url);
    const count = document.querySelector("#position");
    if (count) count.textContent = `${index + 1} / ${slides.length}` + (steps > 1 ? ` · ${/^ja\b/i.test(document.documentElement.lang) ? "ステップ" : "Step"} ${step} / ${steps}` : "");
    const heading = document.querySelector("#slide-title");
    if (heading) loadSteps(manifest, slides[index]).then(sections => {
      const title = sections[step - 1].querySelector(".slot-title")?.textContent.trim() || "";
      if (request === serial && heading.textContent !== title) heading.textContent = title;
    });
    const detail = {key, index, total: slides.length, previousIndex, step, steps, previousStep, direction};
    if (index !== previousIndex) window.dispatchEvent(new CustomEvent("suada:slidechange", {detail}));
    window.dispatchEvent(new CustomEvent("suada:stepchange", {detail}));
    if (auto && direction >= 0 && step < steps) {
      const sections = await loadSteps(manifest, slides[index]);
      const delay = sections[step]?.dataset.auto;
      if (request === serial && delay !== undefined) timer = setTimeout(() => issue("next"), Number(delay));
    }
    const following = adjacent(slides, {index, step: steps}, 1, skip);
    if (following) preload(manifest, slides[following.index]).catch(() => {});
  }
  const request = command || navigate;
  window.addEventListener("suada:navigate", e => request(e.detail?.to, e.detail?.direction).catch(showError));
  if (controls) window.addEventListener("hashchange", () => {
    try { issue(positionFromHash(manifest)); } catch (error) { showError(error); }
  });
  const keys = {ArrowRight: "next", PageDown: "next", ArrowLeft: "prev", PageUp: "prev", Home: "first", End: "last"};
  window.addEventListener("keydown", e => {
    if (e.target.closest?.("input, textarea, select, dialog") || document.querySelector("dialog[open]") || e.defaultPrevented || e.altKey || e.ctrlKey || e.metaKey) return;
    if (e.key.toLowerCase() === "t" && !e.repeat && !e.composedPath()[0].isContentEditable) slideControls.toggleStopwatch();
    if (!controls || !keys[e.key]) return;
    e.preventDefault();
    issue(keys[e.key]);
  });
  if (controls) {
    document.querySelectorAll("[data-to]").forEach(b => b.addEventListener("click", () => issue(b.dataset.to)));
    swipes(document.querySelector("#stage"));
  }
  const events = {step: "suada:stepchange", slide: "suada:slidechange", mount: "suada:shadow-mounted"};
  window.Suada = Object.freeze({
    version: manifest.generatorVersion,
    navigate: request,
    asset: src => manifest.assets?.[src] || src,
    registerTransition(name, handler) {
      if (!/^[a-z][a-z0-9-]*$/.test(name) || ["cut", "fade", "morph"].includes(name) || customTransitions.has(name) || typeof handler !== "function") {
        throw new TypeError("Invalid or duplicate plugin transition");
      }
      customTransitions.set(name, handler);
    },
    on(event, handler) {
      const name = Object.hasOwn(events, event) && events[event];
      if (!name || typeof handler !== "function") throw new TypeError("Expected a Suada event and a handler");
      const listener = ({detail}) => handler(detail);
      window.addEventListener(name, listener);
      return () => window.removeEventListener(name, listener);
    },
    state() {
      const {index, step} = current;
      return {key: slides[index]?.key, index, step, steps: slides[index]?.steps};
    }
  });
  for (const {src, integrity} of manifest.plugins || []) {
    if (!/^assets\/[a-f0-9]{16}-[a-zA-Z0-9][\w.-]*\.m?js$/.test(src) || !/^sha256-[A-Za-z0-9+/]{43}=$/.test(integrity)) throw Error("Invalid plugin module");
    const response = await fetch(window.Suada.asset(src), {integrity});
    if (!response.ok) throw Error(`Cannot load plugin ${src}`);
    const url = URL.createObjectURL(new Blob([await response.arrayBuffer()], {type: "text/javascript"}));
    try {
      const module = await import(url);
      await module.default(window.Suada);
    } finally { URL.revokeObjectURL(url); }
  }
  const initial = initialPosition || positionFromHash(manifest);
  await navigate((initialPosition || controls) && slides.some(s => s.key === initial.key) ? initial : "first");
  window.suadaTimeline = {
    async show(index, step = 1, direction = 0) {
      if (!Number.isInteger(index) || !slides[index] || !Number.isInteger(step) || step < 1 || step > slides[index].steps) {
        throw new RangeError("Unknown slide or step");
      }
      const request = ++serial;
      clearTimeout(timer);
      if (!await draw(index, step, direction, {currentTime: 0}) || request !== serial) return 0;
      requested = current = {index, step};
      return draw.seek(0);
    },
    seek: draw.seek
  };
  async function update(nextManifest, changedKeys) {
    const {index, step} = requested;
    const key = slides[index]?.key;
    const name = Object.keys(manifest.stepNames?.[key] || {}).find(n => manifest.stepNames[key][n] === step);
    if (nextManifest) {
      fragments.delete(manifest);
      Object.assign(manifest, nextManifest);
      slides = manifest.slides;
      visible = visibleIndices();
      installLanguage(manifest);
    } else {
      const cache = fragments.get(manifest);
      for (const slide of slides) if (changedKeys.includes(slide.key)) cache?.delete(slide.src);
    }
    if (nextManifest || changedKeys.includes(key)) {
      const nextIndex = slides.findIndex(slide => slide.key === key);
      const targetStep = (name && manifest.stepNames?.[key]?.[name]) || step;
      await navigate({index: nextIndex < 0 ? Math.min(index, slides.length - 1) : nextIndex, step: targetStep}, 0, true);
    }
  }
  return {get index() { return current.index; }, get step() { return current.step; }, update, display: navigate};
}

// The browser drops a wake lock whenever the page is hidden and offers none over plain HTTP.
export function keepAwake(wanted = () => true) {
  if (!navigator.wakeLock) return;
  let lock;
  async function update() {
    if (document.hidden || !wanted()) {
      await lock?.release();
      lock = null;
    } else if (!lock || lock.released) lock = await navigator.wakeLock.request("screen");
  }
  let queue = Promise.resolve();
  const schedule = () => { queue = queue.then(update).catch(() => {}); };
  for (const event of ["visibilitychange", "fullscreenchange"]) document.addEventListener(event, schedule);
  schedule();
}

// Lay out the last step of every slide on its own page. Slides load on demand, too late for a beforeprint listener.
async function printDeck(manifest) {
  if (document.querySelector("#print")) return;
  const {canvasWidth: width, canvasHeight: height} = manifest;
  const pages = document.createElement("div"), style = document.createElement("style");
  const session = new AbortController();
  pages.id = "print";
  style.textContent = `@page { size: ${width}px ${height}px; margin: 0 }
    #print { position: fixed; inset: 0; overflow: hidden; visibility: hidden }
    #print > div { position: relative; width: ${width}px; height: ${height}px; overflow: hidden; break-after: page }
    #print > :last-child { break-after: auto }
    #print .suada-host { inset: 0 !important; transform: none !important }
    @media print {
      body > :not(#print) { display: none !important }
      #print { position: static; overflow: visible; visibility: visible; print-color-adjust: exact }
    }`;
  const close = () => {
    session.abort();
    pages.remove();
    style.remove();
  };
  document.head.append(style);
  document.body.append(pages);
  try {
    await Promise.all(manifest.slides.map(async (slide, index) => {
      const page = document.createElement("div");
      pages.append(page);
      await viewport(page, manifest, {thumbnail: true, signal: session.signal})(index, slide.steps, 0, {currentTime: 0});
      await Promise.allSettled(Array.from(page.firstChild.shadowRoot.querySelectorAll("img"), image => image.decode()));
    }));
    await document.fonts.ready;
    window.addEventListener("afterprint", close, {once: true});
    window.print();
  } catch (error) {
    close();
    throw error;
  }
}

export function slideOverview(manifest, deck) {
  const overview = document.querySelector("#overview"), toggle = document.querySelector("#overview-toggle");
  let grid;
  function open() {
    grid ||= slideGrid(overview, manifest, slide => {
      overview.close();
      issue({key: slide.key});
    }, {titles: true});
    grid.buttons.forEach((button, index) => button.setAttribute("aria-current", String(index === deck.index)));
    overview.showModal();
    grid.buttons[deck.index].focus();
  }
  overview.addEventListener("keydown", event => {
    if (event.key.toLowerCase() === "o") {
      event.preventDefault();
      overview.close();
    } else grid.move(event);
  });
  if (toggle) toggle.onclick = open;
  return open;
}

// Add reading controls to a built deck. Presenter and preview windows assign these keys themselves.
export async function player(manifest, options) {
  const deck = await viewer(manifest, options);
  const openOverview = slideOverview(manifest, deck);
  const fullscreen = document.querySelector("#fullscreen");
  function toggleFullscreen() {
    (document.fullscreenElement ? document.exitFullscreen() : document.documentElement.requestFullscreen()).catch(showError);
  }
  if (fullscreen) {
    fullscreen.hidden = !document.fullscreenEnabled;
    fullscreen.onclick = toggleFullscreen;
  }
  // On a slide that fills the window, the controls would cover the page number.
  const controls = document.querySelector("nav");
  let idle;
  function showControls() {
    clearTimeout(idle);
    controls.classList.remove("idle");
    idle = setTimeout(() => {
      const nav = controls.getBoundingClientRect(), slide = document.querySelector("#stage .suada-host")?.getBoundingClientRect();
      controls.classList.toggle("idle", !!slide && nav.left < slide.right && nav.right > slide.left && nav.top < slide.bottom && nav.bottom > slide.top);
    }, 2500);
  }
  if (controls) {
    for (const event of ["pointermove", "pointerdown", "resize"]) window.addEventListener(event, showControls);
    showControls();
  }
  keepAwake(() => document.fullscreenElement);
  window.addEventListener("keydown", event => {
    if ((event.ctrlKey || event.metaKey) && !event.altKey && !event.shiftKey && event.key.toLowerCase() === "p" &&
        !document.querySelector(":popover-open")) {
      event.preventDefault();
      printDeck(manifest).catch(showError);
      return;
    }
    const key = event.key.toLowerCase();
    if (event.defaultPrevented || event.repeat || event.altKey || event.ctrlKey || event.metaKey ||
        event.composedPath()[0].closest?.("input, textarea, select, audio, video, [contenteditable]" + (key === " " ? ", a, button, summary" : "")) ||
        document.querySelector("dialog[open], :popover-open")) return;
    if (key === "o") openOverview();
    else if (key === "f" && document.fullscreenEnabled) toggleFullscreen();
    else if (key === " ") issue(event.shiftKey ? "prev" : "next");
    else return;
    event.preventDefault();
  });
  return deck;
}

export function issue(to, direction = 0) {
  window.dispatchEvent(new CustomEvent("suada:navigate", {detail: {to, direction}}));
}

export function showError(error) {
  const box = document.querySelector("#error");
  if (box) { box.textContent = error.message || String(error); box.hidden = false; }
}
