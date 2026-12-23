import {issue} from "./viewer.js";
import {settle} from "./motion.js";

function focusTargets(frame) {
  const slide = frame.lastElementChild;
  const code = slide?.querySelector("pre[data-k]:has(.suada-code-line[data-dim])");
  if (code) return [...code.querySelectorAll(".suada-code-line:not([data-dim])")];
  return [...(slide?.querySelectorAll("[data-mark][data-k]") || [])];
}

function zoomFocus(frame, targets, width, height) {
  settle(frame);
  const host = frame.getRootNode().host;
  const box = frame.getBoundingClientRect();
  const rects = targets.flatMap(el => [...el.getClientRects()]);
  const edge = (key, fn) => fn(...rects.map(r => r[key]));
  const l = edge("left", Math.min), r = edge("right", Math.max);
  const t = edge("top", Math.min), b = edge("bottom", Math.max);
  const zoom = Math.min(3, box.width * .85 / (r-l), box.height * .85 / (b-t));
  if (!(zoom > 1) || matchMedia("(prefers-reduced-motion: reduce)").matches) {
    const outlines = targets.map(el => el.style.outline);
    for (const el of targets) el.style.outline = "3px solid currentColor";
    return () => targets.forEach((el, i) => { el.style.outline = outlines[i]; });
  }
  const offset = (size, center) => size * Math.max(1-zoom, Math.min(0, .5 - zoom * center));
  const x = offset(width, ((l+r)/2 - box.left) / box.width);
  const y = offset(height, ((t+b)/2 - box.top) / box.height);
  const {transform, transformOrigin} = frame.style, overflow = host.style.overflow;
  host.style.overflow = "hidden";
  frame.style.transformOrigin = "0 0";
  frame.style.transform = `translate(${x}px,${y}px) scale(${zoom})`;
  return () => {
    host.style.overflow = overflow;
    Object.assign(frame.style, {transform, transformOrigin});
  };
}

// Escape in the open dialog cancels it, so a second press cannot end the talk either.
export function confirmEnd(event, end) {
  event.preventDefault();
  const dialog = document.createElement("dialog");
  dialog.id = "confirm-end";
  dialog.setAttribute("aria-labelledby", "confirm-end-title");
  dialog.innerHTML = `<h2 id="confirm-end-title">End the presentation?</h2>
    <form method="dialog"><button autofocus>Keep presenting</button> <button value="end">End presentation</button></form>`;
  dialog.onclose = () => {
    dialog.remove();
    if (dialog.returnValue === "end") end();
  };
  document.body.append(dialog);
  dialog.showModal();
}

const svgNS = "http://www.w3.org/2000/svg";
export function presentationTools(manifest, controls, changed, requestBlackout) {
  const stage = document.querySelector("#stage");
  const ink = document.createElementNS(svgNS, "svg");
  const height = 1000 * manifest.canvasHeight / manifest.canvasWidth;
  ink.id = "ink";
  ink.setAttribute("viewBox", `0 0 1000 ${height}`);
  ink.setAttribute("aria-hidden", "true");
  Object.assign(ink.style, {position:"absolute", left:"50%", top:"50%", transform:"translate(-50%,-50%)",
    pointerEvents:"none", touchAction:"none"});
  stage.append(ink);
  new ResizeObserver(() => {
    const w = Math.min(stage.clientWidth, stage.clientHeight * 1000 / height);
    if (ink.style.width && state.zoom) toggleZoom();
    ink.style.width = w + "px";
    ink.style.height = (w * height / 1000) + "px";
  }).observe(stage);

  let state = {black:false, laser:null, strokes:[]};
  let mode = null, drawing = false, count = 0;
  const button = id => document.getElementById(id);
  const frame = stage.querySelector(".suada-host").shadowRoot.querySelector(".suada-frame");
  let restore;
  function updateFocus() {
    const targets = focusTargets(frame);
    const control = button("focus-zoom");
    if (control) {
      control.disabled = !targets.length;
      control.setAttribute("aria-pressed", String(!!state.zoom));
    }
    if (state.zoom && targets.length && !restore) {
      restore = zoomFocus(frame, targets, manifest.canvasWidth, manifest.canvasHeight);
    } else if (!state.zoom && restore) {
      restore();
      restore = null;
    }
  }
  function toggleZoom() {
    if (state.zoom) delete state.zoom;
    else if (focusTargets(frame).length) state.zoom = true;
    else return;
    updateFocus();
    changed();
  }
  window.addEventListener("suada:shadow-mounted", ({detail}) => {
    if (detail.root !== frame.getRootNode()) return;
    restore?.();
    restore = null;
    // Remote snapshots can arrive before their target step is mounted.
    requestAnimationFrame(updateFocus);
  });
  updateFocus();
  function render() {
    stage.classList.toggle("blackout", state.black);
    button("blackout")?.setAttribute("aria-pressed", String(state.black));
    ink.replaceChildren();
    for (const stroke of state.strokes) {
      const line = document.createElementNS(svgNS, "polyline");
      line.setAttribute("points", stroke.map(([x,y]) => `${x*1000},${y*height}`).join(" "));
      ink.append(line);
    }
    if (state.laser) {
      const dot = document.createElementNS(svgNS, "circle");
      dot.setAttribute("cx", String(state.laser[0] * 1000));
      dot.setAttribute("cy", String(state.laser[1] * height));
      dot.setAttribute("r", "7");
      ink.append(dot);
    }
  }
  function notify() {
    render();
    changed();
  }
  function clearInk() {
    drawing = false;
    count = 0;
    state.strokes = [];
    state.laser = null;
    render();
  }
  function clear() {
    delete state.zoom;
    updateFocus();
    clearInk();
  }
  function toggleBlack() { if (requestBlackout) return requestBlackout(); state.black = !state.black; render(); changed(); }
  function select(tool) {
    mode = mode === tool ? null : tool;
    for (const id of ["laser", "draw"]) button(id)?.setAttribute("aria-pressed", String(mode === id));
    ink.style.pointerEvents = mode ? "auto" : "none";
    ink.style.cursor = mode ? "crosshair" : "";
    drawing = false;
    state.laser = null;
    notify();
  }
  function point(e) {
    const rect = ink.getBoundingClientRect();
    const fraction = n => Math.min(1, Math.max(0, Math.round(n * 1000) / 1000));
    return [fraction((e.clientX-rect.left)/rect.width), fraction((e.clientY-rect.top)/rect.height)];
  }
  if (controls) {
    button("focus-zoom")?.addEventListener("click", toggleZoom);
    button("blackout")?.addEventListener("click", toggleBlack);
    for (const id of ["laser", "draw"]) button(id)?.addEventListener("click", () => select(id));
    button("clear-ink")?.addEventListener("click", () => { clearInk(); changed(); });
    ink.onpointerdown = e => {
      if (mode !== "draw" || count >= 4096) return;
      if (e.isTrusted) ink.setPointerCapture(e.pointerId);
      drawing = true;
      const start = point(e);
      state.strokes.push([start, start]);
      count += 2;
      notify();
    };
    ink.onpointermove = e => {
      if (mode === "laser") state.laser = point(e);
      else if (mode === "draw" && drawing && count < 4096) {
        state.strokes.at(-1).push(point(e));
        count++;
      } else return;
      notify();
    };
    ink.onpointerup = ink.onpointercancel = () => { drawing = false; };
    ink.onpointerleave = () => { if (mode === "laser") { state.laser = null; notify(); } };
    const help = button("shortcuts");
    button("help")?.addEventListener("click", () => help.showModal());
    button("dismiss-help")?.addEventListener("click", () => help.close());
    const jump = button("jump");
    function go() {
      const index = Number(jump.value) - 1;
      if (manifest.slides[index] && !manifest.slides[index].skip) { issue({index}); jump.value = ""; jump.blur(); }
      else { jump.setCustomValidity("Choose a visible slide number."); jump.reportValidity(); }
    }
    if (jump) {
      jump.max = String(manifest.slides.length);
      jump.oninput = () => jump.setCustomValidity("");
      jump.onkeydown = e => {
        if (e.key === "Enter") { e.preventDefault(); go(); }
        if (e.key === "Escape") { jump.value = ""; jump.blur(); }
        e.stopPropagation();
      };
      button("go")?.addEventListener("click", go);
    }
    window.addEventListener("keydown", e => {
      if (e.altKey || e.ctrlKey || e.metaKey || e.repeat || document.querySelector("dialog[open]") || e.target.matches("input,textarea,select")) return;
      if (["b", "."].includes(e.key.toLowerCase())) toggleBlack(); // Clickers send a period.
      if (e.key.toLowerCase() === "z") toggleZoom();
      if (e.key === "?" && help) help.showModal();
      if (/^[0-9]$/.test(e.key) && jump) {
        e.preventDefault();
        jump.focus();
        jump.setCustomValidity("");
        jump.value = e.key;
      }
    });
  }
  return {get state() { return state; }, clear, apply(next) {
    if (!next) return;
    const zoomChanged = state.zoom !== next.zoom;
    state = next;
    if (zoomChanged) updateFocus();
    count = state.strokes.reduce((total, stroke) => total + stroke.length, 0);
    render();
  }};
}
