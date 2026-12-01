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
    if (el.hasAttribute("data-suada-glyphs")) units(el, result);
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
  state.from?.remove();
}

export async function transition(frame, from, to, {scale = 1, direction = 0, reducedMotion = false, sections = []} = {}) {
  settle(frame);
  const state = {from, animations: []};
  transitions.set(frame, state);
  const mode = !from || !direction || reducedMotion ? "cut" :
    (direction < 0 ? from.dataset.transition : to.dataset.transition) || "cut";
  const before = mode === "morph" ? snapshot(from) : null;
  if (from) { from.inert = true; from.setAttribute("aria-hidden", "true"); }
  Object.assign(to.style, {position: "absolute", inset: "0"});
  frame.append(to);
  if (mode === "cut") { settle(frame); return; }

  const style = getComputedStyle(to);
  const duration = cssTime(style, "--suada-morph-duration", 420);
  const easing = style.getPropertyValue("--suada-morph-easing").trim() || "cubic-bezier(.22,1,.36,1)";
  const exitTime = cssTime(style, "--suada-exit-duration", 150);
  const enterTime = cssTime(style, "--suada-enter-duration", 220);
  const lag = cssTime(style, "--suada-enter-lag", 110);

  const play = (el, keyframes, duration, delay = 0, easing = "ease-out") => {
    const animation = el.animate(keyframes, {duration, delay, easing, fill: "backwards"});
    state.animations.push(animation);
    return animation.finished.catch(() => {});
  };
  if (mode === "fade") {
    play(to, [{opacity: 0}, {opacity: 1}], enterTime);
  } else {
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
    for (const el of moving) {
      if (getComputedStyle(el).display === "inline" && el.getClientRects().length === 1) el.style.display = "inline-block";
    }
    const positions = moving.map(el => el.getBoundingClientRect());
    moving.forEach((el, i) => {
      const key = el.dataset.k, kept = before.get(key);
      const block = el.closest("[data-suada-glyphs]");
      const delay = Number(el.dataset.delay || block?.dataset.delay || 0);
      const source = kept || (direction > 0 && (earlier.get(Number(el.dataset.fromStep)) || before).get(el.dataset.from));
      if (source) {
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
  }
  from.style.zIndex = "1";
  from.style.pointerEvents = "none";
  play(from, [{opacity: 1}, {opacity: 0}], exitTime).then(() => from.remove());
  await Promise.all(state.animations.map(a => a.finished.catch(() => {})));
  if (transitions.get(frame) === state) settle(frame);
}
