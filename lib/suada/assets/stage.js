import {readJSON, viewer, showError} from "./viewer.js";
import {presentationTools, confirmEnd} from "./presentation-tools.js";

export async function stage(manifest, playMedia) {
  const role = document.documentElement.dataset.session;
  const presenter = !!document.getElementById("audience");
  const controls = role !== "viewer";
  const endpoint = presenter ? "stage" : "stage?audience=1";
  const local = !role && new BroadcastChannel("suada-stage");
  let state = await readJSON(endpoint);
  let queue = Promise.resolve(), pending = 0, paint = 0, lastOverlay, lastNext, panel;
  const stage = document.getElementById("stage");

  function send(intent, data = {}, expected) {
    if (!controls) return Promise.resolve();
    if (presenter && state.operator && state.operator !== role && intent !== "handoff") return Promise.resolve();
    if (!presenter) {
      local?.postMessage({intent, data, revision: state.revision, epoch: state.epoch});
      return Promise.resolve();
    }
    pending++;
    queue = queue.then(async () => {
      if (expected !== undefined && expected !== state.revision) return;
      const {version, sessionId, epoch, revision} = state;
      const commandId = crypto.getRandomValues(new Uint32Array(4)).join("-");
      const body = JSON.stringify({version, sessionId, epoch, baseRevision: revision, commandId, intent, ...data});
      const response = await fetch("stage", {method:"POST", body, headers:{"Content-Type":"application/json"}, signal: AbortSignal.timeout(4000)});
      if (!response.ok) throw new Error(`Stage command failed (${response.status})`);
      await apply(await response.json());
    }).catch(showError).finally(() => pending--);
    return queue;
  }
  const command = async target => {
    if (typeof target === "string") return send(target);
    const key = target.key || manifest.slides[target.index]?.key;
    if (key) await send("jump", {key, step: target.step || 1});
  };
  const deck = await viewer(manifest, {playMedia: false, controls, auto: false, initialPosition: state, command});
  const tools = presentationTools(manifest, controls, () => {
    const {laser, strokes, zoom} = tools.state;
    send("overlay", {overlay: {laser, strokes, zoom}}, state.revision);
  }, () => send("blackout"));
  if (local && presenter) local.onmessage = ({data}) => {
    if (data.epoch === state.epoch) send(data.intent === "toggle" ? (state.running ? "pause" : "start") : data.intent, data.data, data.revision);
  };

  async function apply(next, first = false) {
    if (next.revision < state.revision) return;
    const request = ++paint;
    const moved = next.key !== manifest.slides[deck.index]?.key || next.step !== deck.step;
    const mediaChange = first || moved || state.blackout !== next.blackout || state.fallback !== next.fallback;
    if (next.ended) {
      state = next;
      document.body.replaceChildren(Object.assign(document.createElement("p"), {textContent: "Presentation ended."}));
      if (!presenter) window.close();
      return;
    }
    if (!presenter && next.blackout) stage.classList.add("blackout");
    if (moved) {
      try { await deck.display(next, next.direction); }
      catch (error) {
        if (!presenter) {
          stage.classList.add("blackout");
          lastOverlay = null;
        }
        throw error;
      }
    }
    if (request !== paint) return;
    state = next;
    const root = stage.querySelector(".suada-host").shadowRoot;
    if (mediaChange) {
      for (const media of root.querySelectorAll("audio,video")) {
        media.pause();
        media.hidden = state.fallback;
        if (state.fallback) {
          const fallback = document.createElement("figure");
          fallback.dataset.fallback = "";
          const poster = media.poster || media.dataset.poster;
          if (poster) {
            const image = document.createElement("img");
            image.src = poster;
            image.alt = "";
            image.style.maxWidth = "100%";
            fallback.append(image);
          }
          const label = document.createElement("figcaption");
          label.textContent = media.getAttribute("aria-label") || media.textContent || "Media unavailable";
          fallback.append(label);
          if (!media.nextElementSibling?.hasAttribute("data-fallback")) media.after(fallback);
        } else if (media.nextElementSibling?.hasAttribute("data-fallback")) media.nextElementSibling.remove();
        if (!state.fallback && !state.blackout && playMedia && media.hasAttribute("data-play")) media.play().catch(() => {});
      }
    }
    if (!presenter && stage.classList.contains("blackout") && !state.blackout) {
      await Promise.all([document.fonts.ready, ...Array.from(root.querySelectorAll("img"), img => img.decode())]);
      if (request !== paint) return;
    }
    const overlay = JSON.stringify([state.blackout, state.overlay]);
    if (overlay !== lastOverlay) {
      tools.apply({...state.overlay, black: state.blackout});
      if (presenter) stage.classList.remove("blackout");
      lastOverlay = overlay;
    }
    const following = JSON.stringify(state.next);
    if (presenter && lastNext !== following) {
      window.dispatchEvent(new CustomEvent("suada:upnext", {detail: state.next}));
      lastNext = following;
    }
    panel?.update(state);
  }

  if (presenter) {
    const {stagePanel} = await import("./stage-panel.js");
    panel = stagePanel(manifest, state, send);
    document.getElementById("audience").onclick = () => window.open(document.documentElement.dataset.audience || "present.html", "suada-audience", role ? "noopener" : "");
    document.getElementById("timer").onclick = () => send(state.running ? "pause" : "start");
    document.getElementById("end").onclick = async () => {
      await send("stop");
      if (!state.ended) return;
      setTimeout(() => fetch(role ? "close" : "/__suada/close", {method: "POST", keepalive: true}).catch(showError), 500);
    };
  }
  window.addEventListener("suada:timercontrol", e => send(e.detail.action));
  window.addEventListener("keydown", event => {
    if (event.repeat || event.altKey || event.ctrlKey || event.metaKey || event.target.closest?.("input,textarea,select,dialog") || document.querySelector("dialog[open]")) return;
    if (event.key.toLowerCase() === "f") (document.fullscreenElement ? document.exitFullscreen() : document.documentElement.requestFullscreen()).catch(showError);
    if (!controls) return;
    if (event.code === "Space" && event.target.tagName !== "BUTTON") {
      event.preventDefault();
      if (presenter) document.getElementById("timer").click();
      else local?.postMessage({intent:"toggle", revision:state.revision, epoch:state.epoch});
    }
    if (event.key === "Escape" && presenter) confirmEnd(event, () => document.getElementById("end").click());
    if (event.key.toLowerCase() === "m") send("fallback");
  });
  await apply(state, true);
  async function poll() {
    if (state.ended) return;
    if (!pending) {
      const start = performance.now();
      try {
        const response = await fetch(endpoint, {signal: AbortSignal.timeout(3000)});
        if (!response.ok) throw new Error("Stage disconnected");
        const snapshot = await response.json();
        if (!pending) await apply(snapshot);
        panel?.connection(Math.round(performance.now() - start));
      } catch { panel?.connection(null); }
    }
    setTimeout(poll, presenter ? 180 : 50);
  }
  setTimeout(poll, presenter ? 180 : 50);
  return {deck, manifest, clock: () => ({running: state.running, elapsed: state.elapsedMs,
    sections: state.sections, sectionBudget: state.sectionBudget, current: (manifest.sections || []).findIndex(s => deck.index >= s.start && deck.index <= s.end)})};
}
