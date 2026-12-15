import {readJSON, showError, viewport} from "./viewer.js";
import {inspectSlide} from "./lint.js";

const field = name => document.getElementById("inspect-" + name);
const number = name => field(name).valueAsNumber;
const toggle = field("toggle"), panel = document.querySelector("#inspector"), stage = field("stage");
const selection = document.createElement("div"), guide = document.createElement("div");
selection.id = "inspect-highlight";
guide.id = "inspect-guide";

function button(parent, text, action) {
  const node = document.createElement("button");
  node.textContent = text;
  node.onclick = action;
  parent.append(node);
  return node;
}

function place(node, box, zoom, frame) {
  const origin = stage.getBoundingClientRect();
  Object.assign(node.style, {left: frame.left - origin.left + box.x * zoom + "px",
    top: frame.top - origin.top + box.y * zoom + "px", width: box.width * zoom + "px", height: box.height * zoom + "px"});
  stage.append(node);
}

function theme() {
  const palette = [null, ["#faf9f5", "#20241f"], ["#171a20", "#f6f5ef"], ["#fff", "#101820"]][field("palette").selectedIndex];
  const rules = [];
  if (palette) rules.push("--suada-background: " + palette[0], "--suada-foreground: " + palette[1]);
  if (number("padding") >= 0) rules.push("padding: " + number("padding") + "px");
  if (field("font").value) rules.push("font-family: " + field("font").value);
  if (number("duration") >= 0) rules.push("--suada-morph-duration: " + number("duration") + "ms");
  return field("css").value = rules.length ? ".suada-slide {\n  " + rules.join(";\n  ") + ";\n}" : "";
}

function compareLayouts({layouts, accepts}, origins, slide, width, projection) {
  const frame = slide.parentElement;
  const assigned = new Set(origins.map(row => row.position.slot).filter(name => !name.includes(".")));
  const inspect = node => inspectSlide(node, width, projection, true).filter(row => row.status === "fail");
  const candidates = [];
  const current = slide.dataset.layout;
  const originalOverflow = inspect(slide).filter(row => row.rule === "overflow").length;
  const content = node => node.textContent.trim().replace(/\s+/g, " ");
  for (const [name, html] of Object.entries(layouts)) {
    const template = document.createElement("template");
    template.innerHTML = html;
    const candidate = template.content.querySelector("section");
    if (!candidate) continue;
    candidate.classList.add("suada-slide");
    Object.assign(candidate.dataset, slide.dataset, {layout: name});
    Object.assign(candidate.style, {position: "absolute", inset: "0"});
    const slots = [...candidate.querySelectorAll("slot")];
    const missing = [...assigned].filter(slot => !slots.some(node => node.name === slot));
    const constraints = missing.map(slot => "missing " + slot);
    const contract = slots.map(slot => {
      const items = origins.filter(row => row.position.slot === slot.name);
      const count = items.length;
      const kinds = slot.getAttribute("accepts").split(/\s+/).flatMap(type => accepts[type] || []);
      if (name !== current && items.some(item => !kinds.includes(item.kind))) constraints.push("check type " + slot.name);
      const arity = slot.getAttribute("arity");
      const [min, max = min] = arity.split("..");
      if (count < Number(min) || (max !== "*" && count > Number(max))) constraints.push("arity " + slot.name);
      const originals = slide.querySelectorAll(".slot-" + CSS.escape(slot.name));
      slot.replaceWith(...Array.from(originals, node => node.cloneNode(true)));
      return slot.name + " " + count + "/" + arity + " " + slot.getAttribute("accepts");
    });
    const details = document.createElement("p");
    details.textContent = contract.join(", ");
    field("layouts").append(details);
    if (constraints.length) { details.textContent = name + " · " + constraints.join(", ") + " · " + details.textContent; continue; }
    const target = name === current ? slide : candidate;
    if (target !== slide) frame.append(target);
    const failures = inspect(target);
    if (target !== slide) target.remove();
    candidates.push(target);
    const label = current + " → " + name + " · " + failures.filter(row => row.rule === "overflow").length + " overflow";
    button(details, label, () => {
      frame.replaceChildren(target);
      selection.remove();
      const semantics = content(slide) === content(target) ? "text preserved" : "review text or reading order";
      field("suggestion").textContent = 'Preview only · layout="' + current + '" → "' + name + '" · ' + semantics +
        " · overflow " + originalOverflow + " → " + failures.filter(row => row.rule === "overflow").length;
    });
  }
  candidates.sort((a, b) => Number(b === slide) - Number(a === slide));
  field("suggestion").textContent = "";
  field("suggest").disabled = false;
  field("suggest").onclick = () => {
    const shown = frame.lastElementChild;
    const blocking = new Set(["overflow", "min-font-size", "reserved-area"]);
    try {
      for (const node of candidates) {
        const copy = node.cloneNode(true);
        frame.replaceChildren(copy);
        const initial = parseFloat(getComputedStyle(copy).paddingLeft);
        for (const padding of [null, ...[64, 48, 32, 16].filter(p => p < initial)]) {
          if (padding !== null) copy.style.padding = padding + "px";
          if (inspect(copy).some(row => blocking.has(row.rule))) continue;
          field("suggestion").textContent = 'layout="' + node.dataset.layout + '" · ' +
            (padding === null ? "keep current spacing" : "padding: " + padding + "px");
          return;
        }
      }
      field("suggestion").textContent = "Split this explanation across two steps.";
    } finally { frame.replaceChildren(shown); }
  };
}

function motion(frame, duration) {
  const seek = field("seek"), keys = field("keys");
  keys.replaceChildren();
  const before = frame.childElementCount === 2 ? frame.firstElementChild : null;
  const keyed = slide => new Map(Array.from(slide?.querySelectorAll("[data-k]") || [], node => [node.dataset.k, node]));
  const left = keyed(before), right = keyed(frame.lastElementChild);
  for (const key of new Set([...left.keys(), ...right.keys()])) {
    const to = right.get(key), from = left.get(to?.dataset.from || key);
    const kind = to?.dataset.from ? "derive from " + to.dataset.from : !to ? "exit" : from ? "persist" : "enter";
    const timing = (to || from).getAnimations()[0]?.effect.getComputedTiming();
    button(keys, key + " · " + kind + (timing ? " · " + timing.delay + "–" + timing.endTime + "ms" : ""), () => {
      frame.querySelectorAll("[data-k]").forEach(node => node.style.removeProperty("outline"));
      for (const node of [from, to]) if (node) node.style.outline = "3px solid #05a3fd";
    });
  }
  seek.disabled = !duration;
  seek.max = Math.ceil(duration);
  seek.value = 0;
  seek.oninput();
}

export function inspector(manifest, generation) {
  let session;
  const close = () => {
    if (panel.hidden) return false;
    session?.abort();
    panel.hidden = stage.hidden = true;
    stage.replaceChildren();
    document.querySelector("#stage").inert = false;
    toggle.setAttribute("aria-expanded", "false");
    toggle.focus();
    return true;
  };
  const refresh = () => {
    if (panel.hidden) return;
    session?.abort();
    session = new AbortController();
    render(manifest(), generation(), session.signal).catch(showError);
  };
  toggle.onclick = () => {
    if (close() || !manifest()) return;
    if (!document.querySelector("#overview").hidden) document.querySelector("#overview-toggle").click();
    document.querySelector("#stage").inert = true;
    toggle.setAttribute("aria-expanded", "true");
    stage.hidden = panel.hidden = false;
    field("width").value ||= manifest().canvasWidth;
    field("height").value ||= manifest().canvasHeight;
    refresh();
    field("width").focus();
  };
  panel.onchange = event => { if (event.target !== field("seek")) refresh(); };
  window.addEventListener("suada:stepchange", refresh);
  window.addEventListener("resize", refresh);
  return {close, refresh};
}

async function render(manifest, generation, signal) {
  const {key, index, step} = window.Suada.state();
  const {canvasWidth: width, canvasHeight: height} = manifest;
  field("position").textContent = key + " / " + step;
  field("results").textContent = "Measuring…";
  field("suggest").disabled = true;
  for (const id of ["open", "source", "zoom"]) field(id).hidden = true;
  for (const id of ["issues", "slots", "layouts", "keys", "time", "trace"]) field(id).replaceChildren();
  field("seek").disabled = field("motion").disabled = true;
  const draw = viewport(stage, manifest, {thumbnail: true, signal});
  const host = stage.firstElementChild, root = host.shadowRoot, frame = root.querySelector(".suada-frame");
  const css = document.createElement("style");
  css.textContent = theme();
  root.append(css);
  const [metadata] = await Promise.all([readJSON("inspect.json"), draw(index, step, 0, {currentTime: 0})]);
  if (signal.aborted) return;
  const slide = frame.lastElementChild;
  const images = [...slide.querySelectorAll("img")].map(image => image.decode());
  const ready = await Promise.race([Promise.allSettled(images), new Promise(resolve => setTimeout(resolve, 4000))]);
  if (signal.aborted) return;
  const screenWidth = number("width"), screenHeight = number("height"), bottom = number("bottom");
  if (!(screenWidth > 0 && screenHeight > 0 && bottom >= 0 && bottom <= screenHeight)) {
    field("results").textContent = "Enter a screen size and a reserved area within it.";
    return;
  }
  const scale = Math.min(screenWidth / width, screenHeight / height);
  const offsetX = (screenWidth - width * scale) / 2, offsetY = (screenHeight - height * scale) / 2;
  const reservedBottom = Math.min(height, Math.max(0, (bottom - offsetY) / scale));
  const projection = {scale, reservedBottom};
  if (field("camera").checked) {
    const fraction = id => Math.min(100, Math.max(1, number(id) || 25)) / 100;
    const corner = field("corner").selectedIndex;
    const cameraWidth = Math.max(0, (screenWidth * fraction("camera-width") - offsetX) / scale);
    const cameraHeight = Math.max(0, (screenHeight * fraction("camera-height") - offsetY) / scale);
    projection.camera = {x: corner % 2 ? 0 : width - cameraWidth, y: corner < 2 ? height - cameraHeight : 0,
      width: cameraWidth, height: cameraHeight};
  }
  const rows = inspectSlide(slide, width, projection, true);
  const sizes = rows.filter(row => row.projectedFontPx).map(row => row.projectedFontPx);
  const issues = rows.filter(row => row.status !== "pass");
  field("results").textContent = key + "/" + step + " · " + scale.toFixed(2) + "× · margins " + offsetX.toFixed(1) + " × " +
    offsetY.toFixed(1) + "px · min type " + (sizes.length ? Math.min(...sizes).toFixed(1) + "px" : "unknown") +
    " · " + issues.length + " to review" + (ready?.every(result => result.status === "fulfilled") ? "" : " · image unavailable");
  const box = slide.getBoundingClientRect(), zoom = box.width / width;
  if (projection.camera) {
    const camera = document.createElement("div");
    camera.id = "inspect-camera-guide";
    place(camera, projection.camera, zoom, box);
  }
  if (reservedBottom) place(guide, {x: 0, y: height - reservedBottom, width, height: reservedBottom}, zoom, box);
  const origins = metadata.origins.filter(row => row.position.key === key && row.position.step === step);
  function open(id, file, line) {
    const target = field(id);
    target.hidden = !line;
    target.textContent = (id === "source" ? "Quote " : "Open ") + (file || "deck") + ":" + line;
    target.onclick = async () => {
      const params = new URLSearchParams({line, gen: generation});
      if (file) params.set("file", file);
      try {
        const res = await fetch("/__suada/source", {method: "POST", body: params});
        if (!res.ok) throw new Error(await res.text() || "Reopen the current source line.");
      } catch (err) { showError(err); }
    };
  }
  function select(row) {
    const origin = origins.find(item => item.declaredAt.line === row.line);
    open("open", origin?.declaredAt.file, row.line);
    open("source", origin?.source?.file, origin?.source?.lines[0]);
    host.style.scale = host.style.translate = "";
    field("zoom").hidden = !row.rect || matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (row.rect) place(selection, row.rect, zoom, box);
    field("zoom").onclick = () => {
      if (host.style.scale) {
        host.style.scale = host.style.translate = "";
        place(selection, row.rect, zoom, box);
      } else {
        selection.remove();
        const factor = Math.min(3, width * 0.9 / row.rect.width, height * 0.9 / row.rect.height);
        host.style.scale = factor;
        const actual = slide.getBoundingClientRect();
        const area = stage.getBoundingClientRect();
        host.style.translate = (area.left + area.width / 2 - actual.left - (row.rect.x + row.rect.width / 2) * factor * zoom) + "px " +
          (area.top + area.height / 2 - actual.top - (row.rect.y + row.rect.height / 2) * factor * zoom) + "px";
      }
    };
  }
  for (const row of issues) button(field("issues"), (row.line || "–") + " · " + row.status + " · " + row.message, () => select(row));
  for (const row of origins) {
    const {slot, ordinal} = row.position, {file, line} = row.declaredAt;
    button(field("slots"), slot + "[" + ordinal + "] " + file + ":" + line, () => select(rows.find(r => r.line === line) || {line}));
  }
  field("trace").textContent = metadata.traces[key + "/" + step];
  compareLayouts(metadata, origins, slide, width, projection);
  field("motion").disabled = index === 0 && step === 1;
  field("seek").oninput = () => {
    draw.seek(number("seek"));
    const animations = frame.getAnimations({subtree:true}).length;
    field("time").textContent = `${number("seek")}ms · ${animations} animations`;
  };
  field("motion").onclick = async () => {
    const prev = step === 1 ? index - 1 : index;
    await draw(prev, step === 1 ? manifest.slides[prev].steps : step - 1, 0, {currentTime: 0});
    if (signal.aborted) return;
    await draw(index, step, 1, {currentTime: 0});
    if (!signal.aborted) motion(frame, draw.seek(0));
  };
}
