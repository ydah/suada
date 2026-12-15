import {issue} from "./viewer.js";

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
    ink.style.width = w + "px";
    ink.style.height = (w * height / 1000) + "px";
  }).observe(stage);

  let state = {black:false, laser:null, strokes:[]};
  let mode = null, drawing = false, count = 0;
  const button = id => document.getElementById(id);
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
  function clear() {
    drawing = false;
    count = 0;
    state.strokes = [];
    state.laser = null;
    render();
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
    button("blackout")?.addEventListener("click", toggleBlack);
    for (const id of ["laser", "draw"]) button(id)?.addEventListener("click", () => select(id));
    button("clear-ink")?.addEventListener("click", () => { clear(); changed(); });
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
      if (e.altKey || e.ctrlKey || e.metaKey || e.repeat || help?.open || e.target.matches("input,textarea,select")) return;
      if (e.key.toLowerCase() === "b") toggleBlack();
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
    state = next;
    count = state.strokes.reduce((total, stroke) => total + stroke.length, 0);
    render();
  }};
}
