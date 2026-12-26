import {readJSON, viewer, issue, showError, keepAwake} from "./viewer.js";
import {presentationSync} from "./presentation-sync.js";
import {presentationTools, confirmEnd} from "./presentation-tools.js";

export async function start(manifest, {playMedia = true} = {}) {
  manifest ||= await readJSON("manifest.json");
  keepAwake();
  if (document.documentElement.hasAttribute("data-stage")) {
    const {stage} = await import("./stage.js");
    return stage(manifest, playMedia);
  }
  const role = document.documentElement.dataset.session;
  const controls = role !== "viewer";
  const deck = await viewer(manifest, {skip: true, auto: controls && !window.opener, playMedia, controls});
  const tools = presentationTools(manifest, controls, () => sync());
  const channel = presentationSync(role, receive);
  let timer = {elapsed: 0, since: null, sections: {}};
  // Without an audience window, no other page remembers the timer when the presenter reloads.
  if (!role) {
    try {
      if (performance.getEntriesByType("navigation")[0]?.type === "reload") timer = JSON.parse(sessionStorage.getItem("suada.timer")) || timer;
    } catch {}
    window.addEventListener("pagehide", () => { try { sessionStorage.setItem("suada.timer", JSON.stringify(timer)); } catch {} });
  }
  let remote = null, closed = false;
  function sectionAt(index) {
    return (manifest.sections || []).findIndex(s => index >= s.start && index <= s.end);
  }
  function tick(index) {
    if (timer.since === null) return;
    const now = Date.now();
    const delta = Math.max(0, now - timer.since);
    timer.elapsed += delta;
    const section = sectionAt(index);
    if (section >= 0) timer.sections[section] = (timer.sections[section] || 0) + delta;
    timer.since = now;
  }
  // While a slide from the other window loads, this window is already on its way there.
  function position() {
    return remote || {key: manifest.slides[deck.index]?.key, step: deck.step};
  }
  function sync(direction = 0) {
    if (!controls || closed) return;
    channel.send({type: "state", overlay: tools.state, ...position(), direction, timer});
  }
  function finish() {
    if (closed) return;
    closed = true;
    channel.close();
    document.body.replaceChildren(Object.assign(document.createElement("p"), {textContent: "Presentation ended."}));
    window.close();
  }
  function end() {
    if (closed || !controls) return;
    if (role) {
      fetch("close", {method: "POST"}).then(response => {
        if (!response.ok) throw new Error(`Could not end presentation (${response.status})`);
        finish();
      }).catch(showError);
    } else {
      channel.send({type: "end"});
      fetch("/__suada/close", {method: "POST", keepalive: true}).catch(showError);
      finish();
    }
  }
  function receive(data) {
    if (data.type === "end") { finish(); return; }
    if (data.type === "hello" || data.type === "ready") { sync(); return; }
    if (data.type !== "state") return;
    tools.apply(data.overlay);
    timer = data.timer;
    const target = position();
    if (data.key && (data.key !== target.key || data.step !== target.step)) {
      remote = {key: data.key, step: data.step};
      issue(remote, data.direction);
    }
  }
  window.addEventListener("suada:stepchange", ({detail}) => {
    if (detail.key === remote?.key && detail.step === remote.step) { remote = null; return; }
    remote = null;
    if (detail.previousIndex !== detail.index || detail.previousStep !== detail.step) tools.clear();
    tick(detail.previousIndex);
    sync(detail.direction);
  });
  function timerControl(action) {
    tick(deck.index);
    if (action === "start") timer.since = Date.now();
    if (action === "pause") timer.since = null;
    if (action === "reset") timer = {elapsed: 0, since: null, sections: {}};
    sync();
  }
  window.addEventListener("suada:timercontrol", e => timerControl(e.detail?.action));
  function toggleTimer() {
    window.dispatchEvent(new CustomEvent("suada:timercontrol", {detail: {action: timer.since === null ? "start" : "pause"}}));
  }
  const audience = document.querySelector("#audience");
  if (audience) audience.onclick = () => role
    ? window.open(document.documentElement.dataset.audience, "_blank", "noopener")
    : window.open("present.html", "suada-audience");
  document.querySelector("#end")?.addEventListener("click", end);
  document.querySelector("#timer")?.addEventListener("click", toggleTimer);
  window.addEventListener("keydown", e => {
    if (e.target.closest?.("input, textarea, select, dialog") || document.querySelector("dialog[open]") || e.repeat || e.altKey || e.ctrlKey || e.metaKey) return;
    if (controls && e.code === "Space" && e.target.tagName !== "BUTTON") { e.preventDefault(); toggleTimer(); }
    if (e.key.toLowerCase() === "f") {
      const change = document.fullscreenElement ? document.exitFullscreen() : document.documentElement.requestFullscreen();
      change.catch(showError);
    }
    if (e.key === "Escape" && controls) confirmEnd(e, end);
  });
  channel.send({type: "hello"});
  return {deck, manifest, clock() {
    const delta = timer.since === null ? 0 : Math.max(0, Date.now() - timer.since);
    const sections = {...timer.sections}, i = sectionAt(deck.index);
    if (i >= 0) sections[i] = (sections[i] || 0) + delta;
    return {elapsed: timer.elapsed + delta, running: timer.since !== null, sections, current: i};
  }};
}
