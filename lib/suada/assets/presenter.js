import {adjacent, readJSON, slideOverview, viewport, showError} from "./viewer.js";
import {start} from "./shell.js";

function duration(ms) {
  const seconds = Math.floor(ms / 1000);
  return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`;
}
async function present() {
  const [manifest, {version, notes, warning, search}] = await Promise.all([readJSON("manifest.json"), readJSON("notes.json")]);
  if (search) manifest.search = search;
  const slideNotes = document.querySelector("#notes");
  const stepNotes = document.querySelector("#step-notes");
  const notesWarning = document.querySelector("#notes-warning");
  slideNotes.classList.toggle("plain-notes", version !== 2);
  if (warning) {
    notesWarning.textContent = warning;
    notesWarning.hidden = false;
  }
  let size = 1.15;
  try { size = Number(localStorage.getItem("suada.notesSize")) || size; } catch {}
  slideNotes.parentElement.style.setProperty("--notes-size", size + "rem");
  for (const [id, delta] of [["notes-smaller", -.15], ["notes-larger", .15]]) {
    document.getElementById(id).onclick = () => {
      size = Math.min(3, Math.max(.85, size + delta));
      try { localStorage.setItem("suada.notesSize", size); } catch {}
      slideNotes.parentElement.style.setProperty("--notes-size", size + "rem");
    };
  }
  let noteKey;
  document.querySelector("#title").textContent = manifest.title || document.title;
  for (const stage of document.querySelectorAll(".screen")) {
    stage.style.aspectRatio = `${manifest.canvasWidth}/${manifest.canvasHeight}`;
    stage.style.setProperty("--ratio", manifest.canvasWidth / manifest.canvasHeight);
  }
  const next = viewport(document.querySelector("#next"), manifest);
  window.addEventListener("suada:stepchange", ({detail}) => {
    const note = Object.hasOwn(notes, detail.key) ? notes[detail.key] : null;
    const arrived = detail.key !== noteKey;
    if (arrived) {
      if (version === 2) slideNotes.innerHTML = note?.slide || "";
      else slideNotes.textContent = note || "";
      noteKey = detail.key;
    }
    if (version === 2) {
      const content = note?.steps?.[detail.step];
      stepNotes.hidden = !content;
      stepNotes.innerHTML = content || "";
    }
    if (arrived) slideNotes.parentElement.scrollTop = 0;
    else if (!stepNotes.hidden) slideNotes.parentElement.scrollTop += stepNotes.getBoundingClientRect().top - slideNotes.parentElement.getBoundingClientRect().top;
    if (document.documentElement.hasAttribute("data-stage")) return;
    const following = adjacent(manifest.slides, detail, 1, true);
    next(following?.index, following?.step).catch(showError);
  });
  window.addEventListener("suada:upnext", ({detail}) => {
    next(manifest.slides.findIndex(s => s.key === detail?.key), detail?.step).catch(showError);
  });
  const rows = (manifest.sections || []).map(s => {
    const row = document.createElement("li");
    document.querySelector("#agenda").append(row);
    return row;
  });
  document.querySelector("#agenda-panel").hidden = !rows.length;
  const session = await start(manifest, {playMedia: false});
  // A clicked button keeps the focus, so Space would press it again instead of starting or pausing the timer.
  window.addEventListener("click", event => { if (event.detail) event.target.closest?.("button")?.blur(); }, true);
  const openOverview = slideOverview(manifest, session.deck);
  window.addEventListener("keydown", event => {
    if (event.key.toLowerCase() !== "o" || event.repeat || event.altKey || event.ctrlKey || event.metaKey ||
        event.target.closest?.("input, textarea, select, dialog") || document.querySelector("dialog[open]")) return;
    event.preventDefault();
    openOverview();
  });
  // Stage sessions show the time left in their forecast, because --limit can replace the planned time.
  const planned = document.documentElement.hasAttribute("data-stage") ? null : manifest.plannedDurationMs;
  const clock = document.querySelector("#clock"), now = document.querySelector("#now"), button = document.querySelector("#timer");
  const reset = document.querySelector("#reset-timer");
  reset.onclick = () => window.dispatchEvent(new CustomEvent("suada:timercontrol", {detail: {action: "reset"}}));
  function update() {
    const state = session.clock();
    clock.textContent = duration(state.elapsed) + (planned ? ` / ${duration(planned)}` : "");
    clock.toggleAttribute("data-over", !!planned && state.elapsed > planned);
    now.textContent = new Date().toLocaleTimeString([], {hour: "2-digit", minute: "2-digit"});
    button.textContent = state.running ? button.dataset.pause : button.dataset.start;
    button.setAttribute("aria-pressed", String(state.running));
    reset.hidden = document.documentElement.hasAttribute("data-stage") || state.running || !state.elapsed;
    const words = document.querySelector("#agenda-panel").dataset;
    rows.forEach((row, i) => {
      const section = manifest.sections[i];
      const unmeasured = state.sectionBudget && state.sections[i] == null;
      const actual = state.sections[i] || 0, planned = state.sectionBudget?.[i] ?? section.plannedMs;
      row.textContent = `${section.name}: ${unmeasured ? words.unmeasured : duration(actual)}`;
      if (planned) {
        const difference = actual - planned;
        const pace = difference > 0 ? "over" : difference < 0 ? "under" : "on time";
        row.dataset.pace = !unmeasured && (actual || state.current === i) ? pace : "";
        row.textContent += ` / ${duration(planned)}`;
        if (row.dataset.pace) row.textContent += difference ? ` · ${duration(Math.abs(difference))} ${words[pace]}` : ` · ${words.even}`;
      }
      if (state.current === i) row.setAttribute("aria-current", "step"); else row.removeAttribute("aria-current");
    });
  }
  update();
  setInterval(update, 250);
}
present().catch(showError);
