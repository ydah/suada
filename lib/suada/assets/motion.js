const transitions = new WeakMap();

function cssTime(style, name, fallback) {
  const value = style.getPropertyValue(name).trim();
  const match = /^([\d.]+)(ms|s)$/.exec(value);
  if (!match) return fallback;
  const ms = Number(match[1]) * (match[2] === "s" ? 1000 : 1);
  return Number.isFinite(ms) ? ms : fallback;
}

function snapshot(section) {
  const keys = new Map();
  for (const el of section.querySelectorAll("[data-k]")) {
    const style = getComputedStyle(el);
    keys.set(el.dataset.k, {el, rect: el.getBoundingClientRect(), color: style.color, bg: style.backgroundColor});
  }
  return keys;
}

function units(parent, result = []) {
  for (const el of parent.children) {
    if (el.matches('[data-suada-glyphs], [data-morph="text"]')) units(el, result);
    else if (el.hasAttribute("data-k") || !el.querySelector("[data-k]")) result.push(el);
    else units(el, result);
  }
  return result;
}

export function settle(frame) {
  const state = transitions.get(frame);
  if (!state) return;
  transitions.delete(frame);
  state.animations.forEach(animation => animation.cancel());
  for (const [el, display] of state.inlineDisplays) el.style.display = display;
  state.to.style.opacity = state.opacity;
  state.from?.remove();
}

export function seek(frame, milliseconds) {
  if (!Number.isFinite(milliseconds) || milliseconds < 0) throw new RangeError("Expected a non-negative time in milliseconds");
  const state = transitions.get(frame);
  if (!state) return 0;
  for (const animation of state.animations) {
    animation.pause();
    animation.currentTime = milliseconds;
  }
  return state.duration;
}

export async function transition(frame, from, to, {scale = 1, direction = 0, reducedMotion = false, sections = [], currentTime, customTransitions} = {}) {
  settle(frame);
  const state = {from, to, opacity: to.style.opacity, animations: [], duration: 0, inlineDisplays: new Map()};
  transitions.set(frame, state);
  const mode = !from || !direction || reducedMotion ? "cut" :
    (direction < 0 ? from.dataset.transition : to.dataset.transition) || "cut";
  if (from) { from.inert = true; from.setAttribute("aria-hidden", "true"); }
  Object.assign(to.style, {position: "absolute", inset: "0"});
  if (mode !== "cut") to.style.opacity = "0";
  frame.append(to);
  if (mode === "cut") from?.remove();
  await decorate(to, {scale});
  if (transitions.get(frame) !== state) return;
  if (mode === "cut") { settle(frame); return; }
  to.style.opacity = state.opacity;

  const style = getComputedStyle(to);
  const duration = cssTime(style, "--suada-morph-duration", 420);
  const easing = style.getPropertyValue("--suada-morph-easing").trim() || "cubic-bezier(.22,1,.36,1)";
  const exitTime = cssTime(style, "--suada-exit-duration", 150);
  const enterTime = cssTime(style, "--suada-enter-duration", 220);
  const lag = cssTime(style, "--suada-enter-lag", 110);

  const play = (el, keyframes, duration, delay = 0, easing = "ease-out") => {
    const animation = el.animate(keyframes, {duration, delay, easing, fill: currentTime === undefined ? "backwards" : "both"});
    state.duration = Math.max(state.duration, duration + delay);
    state.animations.push(animation);
    return animation.finished.catch(() => {});
  };
  if (customTransitions?.has(mode)) {
    customTransitions.get(mode)({from, to, play, direction, duration, easing});
  } else if (mode === "fade") {
    play(to, [{opacity: 0}, {opacity: 1}], enterTime);
  } else {
    const before = snapshot(from);
    const earlier = new Map();
    if (direction > 0) {
      for (const el of to.querySelectorAll("[data-from-step]")) {
        const step = Number(el.dataset.fromStep);
        if (earlier.has(step) || !sections[step - 1]) continue;
        const ghost = sections[step - 1].cloneNode(true);
        Object.assign(ghost.style, {position: "absolute", inset: "0", visibility: "hidden"});
        ghost.inert = true;
        frame.append(ghost);
        earlier.set(step, snapshot(ghost));
        ghost.remove();
      }
    }
    const moving = units(to);
    const stagger = direction > 0 ? Number(to.dataset.stagger || 0) : 0;
    const delays = new Map();
    let entrant = 0;
    for (const el of moving) {
      const block = el.closest('[data-suada-glyphs], [data-morph="text"]');
      let delay = Number(el.dataset.delay || block?.dataset.delay || 0);
      if (!before.has(el.dataset.k) && !el.dataset.from && (el.dataset.in || block?.dataset.in) !== "none") {
        delay += stagger * entrant++;
      }
      delays.set(el, delay);
    }
    const after = to.querySelector(".suada-call") ? snapshot(to) : null;
    function callDelay(el) {
      const waitFraction = style.getPropertyValue("--suada-call-wait").trim();
      const fraction = waitFraction === "" ? .45 : Number(waitFraction);
      return Math.max(60, ...callTargets(el, to).map(target => {
        const key = target.dataset.k, previous = before.get(key);
        if (!previous) return lag + (delays.get(target) || 0) + enterTime;
        const r = after.get(key).rect, old = previous.rect;
        return ["left", "top", "width", "height"].some(k => Math.abs(old[k] - r[k]) > .5 * scale) ? duration * fraction : 60;
      }));
    }
    for (const el of moving) {
      if (getComputedStyle(el).display === "inline" && el.getClientRects().length === 1) {
        state.inlineDisplays.set(el, el.style.display);
        el.style.display = "inline-block";
      }
    }
    const positions = moving.map(el => el.getBoundingClientRect());
    moving.forEach((el, i) => {
      const key = el.dataset.k, kept = before.get(key);
      const block = el.closest('[data-suada-glyphs], [data-morph="text"]');
      const delay = delays.get(el);
      const source = kept || (direction > 0 && (earlier.get(Number(el.dataset.fromStep)) || before).get(el.dataset.from));
      if (direction > 0 && el.matches(".suada-call") && !kept) {
        el.setAttribute("data-suada-enter", "");
        play(el, [{opacity: 0}, {opacity: 1}], enterTime, callDelay(el) + delay, easing);
      } else if (source) {
        if (kept) kept.el.style.visibility = "hidden";
        const r = positions[i], original = source.rect;
        const dx = (original.left - r.left) / scale, dy = (original.top - r.top) / scale;
        const sy = r.height ? original.height / r.height : 1;
        const box = el.matches(".suada-plate,.suada-mark");
        const sx = box && r.width ? original.width / r.width : sy;
        const target = getComputedStyle(el);
        if (Math.abs(dx) < .01 && Math.abs(dy) < .01 && Math.abs(sx - 1) < .001 && Math.abs(sy - 1) < .001 &&
            source.color === target.color && source.bg === target.backgroundColor) return;
        play(el, [{transformOrigin: "0 0", transform: `translate(${dx}px,${dy}px) scale(${sx},${sy})`, color: source.color, backgroundColor: source.bg},
                  {transformOrigin: "0 0", transform: "none", color: target.color, backgroundColor: target.backgroundColor}],
             duration, kept ? 0 : delay, easing);
      } else {
        const effect = direction < 0 ? "fade" : el.dataset.in || block?.dataset.in || "fade";
        if (effect === "none") return;
        el.setAttribute("data-suada-enter", "");
        if (effect === "rise") {
          play(el, [{opacity: 0, transform: "translateY(.6em)"}, {opacity: 1, transform: "none"}], enterTime + 140, lag + delay, easing);
        } else if (effect === "draw") {
          play(el, [{transformOrigin: "left", transform: "scaleX(0)"}, {transformOrigin: "left", transform: "scaleX(1)"}],
               enterTime + 80, lag + 50 + delay, "ease-in-out");
        } else {
          play(el, [{opacity: 0}, {opacity: 1}], enterTime, direction < 0 ? 0 : lag + delay);
        }
      }
    });
    for (const code of to.querySelectorAll("pre[data-k]")) {
      const prior = before.get(code.dataset.k)?.el;
      if (!prior) continue;
      const previousLines = prior.querySelectorAll(".suada-code-line");
      code.querySelectorAll(".suada-code-line").forEach((line, i) => {
        const old = previousLines[i];
        if (old && old.hasAttribute("data-dim") !== line.hasAttribute("data-dim")) {
          play(line, [{opacity: getComputedStyle(old).opacity}, {opacity: getComputedStyle(line).opacity}], duration, 0, easing);
        }
      });
    }
    if (direction > 0 && from.querySelector('[data-out="sink"], [data-out="none"]')) {
      const destination = new Set(Array.from(to.querySelectorAll("[data-k]"), el => el.dataset.k));
      for (const el of units(from)) {
        if (destination.has(el.dataset.k)) continue;
        const effect = el.closest("[data-out]")?.dataset.out;
        if (effect === "none") el.style.visibility = "hidden";
        if (effect === "sink") {
          if (getComputedStyle(el).display === "inline") el.style.display = "inline-block";
          play(el, [{transform: "none"}, {transform: "translateY(.6em)"}], exitTime);
        }
      }
    }
  }
  from.style.zIndex = "1";
  from.style.pointerEvents = "none";
  const exited = play(from, [{opacity: 1}, {opacity: 0}], exitTime);
  if (currentTime !== undefined) return seek(frame, currentTime);
  exited.then(() => from.remove());
  await Promise.all(state.animations.map(a => a.finished.catch(() => {})));
  if (transitions.get(frame) === state) settle(frame);
}
const canvas = document.createElement("canvas").getContext("2d");
const graphemes = new Intl.Segmenter(undefined, {granularity: "grapheme"});

function bounds(boxes) {
  return {
    left: Math.min(...boxes.map(r => r.left)), top: Math.min(...boxes.map(r => r.top)),
    right: Math.max(...boxes.map(r => r.right)), bottom: Math.max(...boxes.map(r => r.bottom))
  };
}

function place(box, rect, section, scale, padding = 0) {
  const origin = section.getBoundingClientRect();
  Object.assign(box.style, {
    position: "absolute", pointerEvents: "none",
    left: `${(rect.left - origin.left) / scale - section.clientLeft - padding}px`,
    top: `${(rect.top - origin.top) / scale - section.clientTop - padding}px`,
    width: `${(rect.right - rect.left) / scale + 2 * padding}px`,
    height: `${(rect.bottom - rect.top) / scale + 2 * padding}px`
  });
}

function textLines(element, scale) {
  const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT);
  const range = document.createRange();
  const nodes = [];
  for (let node = walker.nextNode(); node; node = walker.nextNode()) nodes.push(node);
  const text = nodes.map(node => node.data).join("");
  const lines = [];
  let i = 0, offset = 0;
  let fontElement, size, cap, xHeight;
  for (const {segment, index} of graphemes.segment(text)) {
    if (!segment.trim()) continue;
    while (index >= offset + nodes[i].length) offset += nodes[i++].length;
    const start = nodes[i];
    range.setStart(start, index - offset);
    const end = index + segment.length;
    while (end > offset + nodes[i].length) offset += nodes[i++].length;
    range.setEnd(nodes[i], end - offset);
    const r = range.getBoundingClientRect();
    if (!r.width || !r.height) continue;

    if (fontElement !== start.parentElement) {
      fontElement = start.parentElement;
      const style = getComputedStyle(fontElement);
      canvas.font = `${style.fontStyle} ${style.fontWeight} ${style.fontSize} ${style.fontFamily}`;
      size = parseFloat(style.fontSize);
      cap = canvas.measureText("H").actualBoundingBoxAscent;
      xHeight = canvas.measureText("x").actualBoundingBoxAscent;
    }
    const metrics = canvas.measureText(segment);
    const baseline = r.top + metrics.fontBoundingBoxAscent * scale;
    const ascent = /[^\x00-\x7F]/.test(segment) ? metrics.actualBoundingBoxAscent : /[a-z]/.test(segment) ? xHeight : cap;
    const ink = {left: r.left - metrics.actualBoundingBoxLeft * scale,
                 right: r.right - (metrics.width - metrics.actualBoundingBoxRight) * scale,
                 top: baseline - ascent * scale, bottom: baseline + Math.max(0, metrics.actualBoundingBoxDescent) * scale};
    const previous = lines.at(-1);
    if (previous && Math.abs(baseline - previous.baseline) < size * .3 * scale) {
      previous.rect = bounds([previous.rect, ink]);
    } else {
      lines.push({rect: ink, baseline, size});
    }
  }
  return lines;
}

function markerBoxes(section, scale) {
  const groups = [];
  for (const block of section.querySelectorAll("[data-suada-glyphs]")) {
    let group;
    for (const glyph of block.querySelectorAll(".suada-g")) {
      const tone = glyph.dataset.mark;
      if (!tone) { group = null; continue; }
      const line = textLines(glyph, scale)[0];
      const rect = glyph.getBoundingClientRect();
      if (!group || tone !== group.tone || Math.abs(rect.top - group.top) >= 4 * scale ||
          Math.abs(rect.left - group.right) >= 4 * scale) {
        group = {tone, key: glyph.dataset.k, top: rect.top, right: rect.right, wipe: false, boxes: [], size: 0};
        groups.push(group);
      }
      group.right = rect.right;
      group.wipe ||= glyph.dataset.markIn === "wipe";
      if (line) { group.boxes.push(line.rect); group.size = line.size; }
    }
  }
  for (const [i, span] of [...section.querySelectorAll("[data-mark]:not(.suada-g)")].entries()) {
    textLines(span, scale).forEach((line, n) => groups.push({
      tone: span.dataset.mark, key: `${span.dataset.k || `~span${i}`}/${n}`, wipe: span.dataset.markIn === "wipe",
      boxes: [line.rect], size: line.size
    }));
  }
  return groups;
}

function drawDecorations(section, scale) {
  const output = document.createDocumentFragment();
  function box(name, key) {
    const el = document.createElement("div");
    el.className = name;
    el.dataset.k = key;
    el.setAttribute("aria-hidden", "true");
    el.style.zIndex = name === "suada-plate" ? "-2" : "-1";
    output.append(el);
    return el;
  }
  if (getComputedStyle(section).position === "static") section.style.position = "relative";
  section.style.isolation = "isolate";
  section.querySelectorAll(":scope > .suada-mark, :scope > .suada-plate").forEach(el => el.remove());
  for (const block of section.querySelectorAll("[data-suada-glyphs]")) {
    const plate = box("suada-plate", `plate:${block.dataset.k || block.dataset.plateKey}`);
    place(plate, block.getBoundingClientRect(), section, scale);
  }
  const value = getComputedStyle(section).getPropertyValue("--suada-mark-padding").trim();
  const padding = value === "" ? .14 : Number(value);
  for (const group of markerBoxes(section, scale)) {
    if (!group.boxes.length) continue;
    const mark = box("suada-mark", `mark:${group.key}`);
    mark.dataset.tone = group.tone;
    mark.classList.toggle("suada-tone-b", group.tone === "b");
    if (group.wipe) mark.dataset.in = "draw";
    place(mark, bounds(group.boxes), section, scale, padding * group.size);
  }
  section.prepend(output);
}

function callTargets(call, section) {
  return call.dataset.on.trim().split(/[\s,]+/).map(key => section.querySelector(`[data-k="${CSS.escape(key)}"]`)).filter(Boolean);
}

const preferredBelow = new WeakMap();
function positionCalls(section, scale) {
  const frame = section.getBoundingClientRect();
  const placed = [];
  for (const call of section.querySelectorAll(".suada-call")) {
    const targets = callTargets(call, section);
    if (!targets.length) continue;
    call.classList.toggle("suada-tone-b", call.dataset.tone === "b");
    Object.assign(call.style, {position: "absolute", margin: "0", maxWidth: "calc(100% - 24px)", boxSizing: "border-box"});
    const target = bounds(targets.map(el => el.getBoundingClientRect()));
    const center = ((target.left + target.right) / 2 - frame.left) / scale;
    const size = call.getBoundingClientRect();
    const left = Math.max(12, Math.min(center - size.width / (2 * scale), (frame.width - size.width) / scale - 12));
    call.style.left = `${left}px`;
    if (!preferredBelow.has(call)) preferredBelow.set(call, call.hasAttribute("data-below"));
    const right = left + size.width / scale, height = size.height / scale;
    const obstacles = placed.filter(box => box.left < right + 8 && box.right > left - 8);
    const above = (target.top - frame.top) / scale - height - 8;
    const below = (target.bottom - frame.top) / scale + 8;
    const limit = frame.height / scale - height - 12;
    const sides = preferredBelow.get(call) ? [below, above] : [above, below];
    // Try both sides before stacking labels farther away from their target.
    const candidates = sides.concat(obstacles.flatMap(box => [box.top - height - 8, box.bottom + 8])
      .filter(y => y <= above || y >= below).sort((a,b) => Math.abs(a - sides[0]) - Math.abs(b - sides[0])));
    const top = candidates.find(y => y >= 12 && y <= limit &&
      obstacles.every(box => y + height + 8 <= box.top || y >= box.bottom + 8))
      ?? Math.max(12, Math.min(limit, sides[0]));
    placed.push({left, right, top, bottom: top + height});
    call.toggleAttribute("data-below", top >= below);
    call.style.top = `${top}px`;
    call.style.setProperty("--suada-call-tail", `${center - left}px`);
  }
}

export async function decorate(section, {scale = 1} = {}) {
  section.getBoundingClientRect(); // Trigger font requests before waiting for them.
  await document.fonts.ready;
  if (!section.querySelector("[data-suada-glyphs], [data-mark], .suada-call")) return;
  drawDecorations(section, scale);
  positionCalls(section, scale);
}
