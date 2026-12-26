import {readJSON, showError} from "./viewer.js";

// Each English text is a whole quoted string or element, because the server replaces it for a Japanese deck.
const byId = id => document.getElementById(id);
function time(ms) {
  if (ms == null) return "unmeasured";
  const seconds = Math.round(Math.abs(ms) / 1000);
  return (ms < 0 ? "−" : "") + Math.floor(seconds / 60) + ":" + String(seconds % 60).padStart(2, "0");
}

export function stagePanel(manifest, initial, send) {
  const bar = document.createElement("div");
  bar.id = "stage-bar";
  bar.innerHTML = `
    <output id="forecast" aria-label="Time forecast"></output>
    <output id="link-status"></output>
    <output id="team" aria-live="polite" hidden></output>
    <button id="handoff" hidden></button>
    <button id="project" hidden>Project this position</button>
    <button id="return" hidden>Return to talk</button>
    <button id="fallback">Media fallback (M)</button>
    <details id="stage-controls"><summary>Routes, questions and rehearsal</summary>
      <div><label>Route <select id="route"></select></label><button id="adopt">Use route</button><output id="saving"></output></div>
      <div><label>Find slide <input id="find-slide" type="search"></label>
        <select id="destination" aria-label="Destination"></select>
        <button id="detour">Show supplement</button><button id="visit">Go to slide</button>
        <button id="bookmark">Bookmark current step</button><button id="recall" disabled>Recall</button>
      </div>
      <div><button id="queue">Add to queue</button><button id="dequeue" disabled>Show queued slide</button><output id="queued"></output></div>
      <div><button id="swap">Swap screens</button><button id="large-clock">Large clock</button>
        <label>Next key <select id="next-key"><option value="">Default</option><option>Enter</option><option>n</option><option>j</option></select></label>
      </div>
      <details><summary>Venue check</summary><ol>
        <li>Open the audience window and check the display. Mirroring can expose private notes.</li>
        <li>Press F to check fullscreen, margins and text size.</li>
        <li>Check sound and the media fallback with M.</li>
        <li>Test the clicker, blackout with B, and your backup HTML or PDF.</li>
      </ol></details>
      <p id="run-id"></p>
      <button id="reset-run">Reset timer and start a new run</button><button id="runs">Compare rehearsals</button><div id="history"></div>
    </details>
    <p id="save-warning" role="alert" hidden></p>`;
  document.querySelector("header").after(bar);
  const seat = document.documentElement.dataset.session;
  byId("handoff").onclick = () => send("handoff");
  if (seat === "copresenter") {
    for (const id of ["runs", "reset-run", "end"]) byId(id).hidden = true;
  }
  const route = byId("route"), target = byId("destination"), queued = [];
  let state = initial, mark;
  byId("reset-run").onclick = () => send("reset");
  for (const name of state.routes) route.add(new Option(name, name));
  route.value = state.route;
  route.onchange = () => {
    window.dispatchEvent(new CustomEvent("suada:upnext", {detail: state.alternatives[route.value]}));
  };
  byId("adopt").onclick = () => send("route", {route: route.value});
  byId("project").onclick = () => send("project");
  byId("return").onclick = () => send("return");
  byId("fallback").onclick = () => send("fallback");
  function search() {
    target.replaceChildren();
    const text = byId("find-slide").value.toLocaleLowerCase();
    for (const {key, index} of manifest.slides) {
      const label = `${index + 1}. ${key} · ${state.titles[key]}`;
      if ((label + " " + (manifest.search?.[key] || "")).toLocaleLowerCase().includes(text)) target.add(new Option(label, key));
    }
    for (const id of ["detour", "visit", "queue"]) byId(id).disabled = !target.value;
  }
  search();
  byId("find-slide").oninput = search;
  byId("detour").onclick = () => send("detour", {key: target.value});
  byId("visit").onclick = () => send("jump", {key: target.value});
  byId("bookmark").onclick = () => {
    mark = {key: state.key, step: state.step};
    byId("recall").disabled = false;
    byId("recall").textContent = `${"Recall"} ${mark.key}/${mark.step}`;
  };
  byId("recall").onclick = () => send("jump", mark);
  function queue() {
    byId("queued").textContent = queued.join(" → ");
    byId("dequeue").disabled = !queued.length;
  }
  byId("queue").onclick = () => { queued.push(target.value); queue(); };
  byId("dequeue").onclick = () => { send("detour", {key: queued.shift()}); queue(); };
  const save = (id, value) => { try { localStorage.setItem("suada." + id, value); } catch {} };
  const load = id => { try { return localStorage.getItem("suada." + id); } catch { return null; } };
  for (const id of ["large-clock", "swap"]) {
    document.body.classList.toggle(id, load(id) === "true");
    byId(id).onclick = () => save(id, document.body.classList.toggle(id));
  }
  byId("next-key").value = load("next-key") || "";
  byId("next-key").onchange = e => save("next-key", e.target.value);
  window.addEventListener("keydown", e => {
    if (!e.repeat && !e.altKey && !e.ctrlKey && !e.metaKey && !e.target.closest?.("input,button,textarea,select,dialog,summary") && e.key === byId("next-key").value) send("next");
  });
  async function history() {
    const list = byId("history");
    list.replaceChildren();
    for (const [key, stat] of Object.entries(state.statistics)) {
      const row = document.createElement("p");
      row.textContent = `${key} · ${"median"} ${time(stat.medianMs)} · ${"measured runs"} ${stat.count} · ${time(stat.minMs)}–${time(stat.maxMs)}`;
      list.append(row);
    }
    for (const run of await readJSON("runs")) {
      const row = document.createElement("p");
      row.textContent = `${run.id} · ${run.route} · ${run.complete ? "complete" : "partial"} · ${time(run.elapsedMs)} · ${"longest detour"} ${time(run.longestDetourMs)} `;
      for (const [name, ms] of run.overruns) row.textContent += ` · ${name} ${"over by"} ${time(ms)}`;
      if (run.ended) {
        const remove = document.createElement("button");
        remove.textContent = "Delete run";
        remove.onclick = async () => {
          if (confirm(`${"Delete this run and its recovery data?"} ${run.id}`)) {
            await send("delete", {id:run.id});
            history().catch(showError);
          }
        };
        row.append(remove);
      }
      list.append(row);
    }
    if (!list.children.length) list.textContent = "No previous rehearsals for this plan.";
  }
  byId("runs").onclick = () => history().catch(showError);
  return {
    update(next) {
      if (state.revision !== next.revision) {
        route.value = next.pendingRoute || next.route;
        window.dispatchEvent(new CustomEvent("suada:upnext", {detail: next.next}));
      }
      state = next;
      if (state.operator) {
        byId("handoff").hidden = seat !== "controller";
        byId("handoff").textContent = state.operator === "controller" ? "Hand over" : "Take back control";
        byId("team").hidden = false;
        const nextSpeaker = state.operator === "controller" ? "co-presenter" : "host";
        byId("team").textContent = [state.operator === seat ? "Your turn" : "Observing", "Next: " + nextSpeaker,
          state.cue === "wrap" ? "Wrap up" : state.cue === "hold" ? "Hold" : ""].filter(Boolean).join(" · ");
      }
      byId("run-id").textContent = "Session " + state.sessionId;
      const left = state.limitMs == null ? null : state.limitMs - state.elapsedMs;
      const over = state.estimateMs == null || left == null ? null : state.estimateMs - left;
      const options = Object.entries(state.savingsMs).map(([name, ms]) => `${name} ${"saves"} ${time(ms)}`);
      const budget = state.statistics[state.key]?.medianMs ?? state.budget?.[state.key];
      byId("forecast").textContent = [
        state.blackout ? "BLACKOUT" : "", state.route, `${time(left)} ${"left"}`, `${"estimate"} ${time(state.estimateMs)}`,
        over == null ? "" : `${time(Math.abs(over))} ${over > 0 ? "over" : "spare"}`,
        `${state.key} ${time(state.slides[state.key] ?? 0)} / ${time(budget)} ${state.statistics[state.key] ? "median" : "planned"}`, ...options
      ].filter(Boolean).join(" · ");
      byId("saving").textContent = state.pendingRoute ? "On return: " + state.pendingRoute : options.join(" · ");
      byId("project").hidden = !state.restored;
      byId("blackout").disabled = !!state.restored;
      byId("return").hidden = !state.returnTo;
      if (state.returnTo) byId("return").textContent = `${"Return to"} ${state.returnTo.key}/${state.returnTo.step}`;
      const warning = byId("save-warning");
      warning.textContent = state.warning ? state.warning + " Last save: " + time(state.savedAt) : state.inputChanged ? "Source changed since the checkpoint. Check your notes." : "";
      warning.hidden = !warning.textContent;
    },
    connection(ms) { byId("link-status").textContent = ms == null ? "Disconnected · retrying" : `${"Connected"} · ${ms} ms`; }
  };
}
