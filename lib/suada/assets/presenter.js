import {adjacent, readJSON, viewport, showError} from "./viewer.js";
import {start} from "./shell.js";

function duration(ms) {
  const seconds = Math.floor(ms / 1000);
  return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`;
}
async function present() {
  const [manifest, {notes}] = await Promise.all([readJSON("manifest.json"), readJSON("notes.json")]);
  document.querySelector("#title").textContent = manifest.title || "Presenter view";
  for (const stage of document.querySelectorAll(".screen")) stage.style.aspectRatio = `${manifest.canvasWidth}/${manifest.canvasHeight}`;
  const next = viewport(document.querySelector("#next"), manifest);
  window.addEventListener("suada:stepchange", ({detail}) => {
    document.querySelector("#notes").textContent = notes[detail.key] || "";
    const following = adjacent(manifest.slides, detail, 1, true);
    next(following?.index, following?.step).catch(showError);
  });
  const rows = (manifest.sections || []).map(s => {
    const row = document.createElement("li");
    document.querySelector("#agenda").append(row);
    return row;
  });
  document.querySelector("#agenda-panel").hidden = !rows.length;
  const session = await start(manifest);
  const clock = document.querySelector("#clock"), button = document.querySelector("#timer");
  function update() {
    const state = session.clock();
    clock.textContent = duration(state.elapsed);
    button.textContent = state.running ? "Pause timer" : "Start timer";
    button.setAttribute("aria-pressed", String(state.running));
    rows.forEach((row, i) => {
      const section = manifest.sections[i];
      row.textContent = `${section.name}: ${duration(state.sections[i] || 0)} / ${duration(section.plannedMs || 0)}`;
      if (state.current === i) row.setAttribute("aria-current", "step"); else row.removeAttribute("aria-current");
    });
  }
  update();
  setInterval(update, 250);
}
present().catch(showError);
