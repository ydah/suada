import {showError} from "./viewer.js";

export function presentationSync(role, receive) {
  const sender = [...crypto.getRandomValues(new Uint32Array(4))].join("-");
  // Two windows operated at the same moment would swap their states and stay apart. The latest state wins everywhere,
  // and the sender breaks a tie. Revisions follow the clock, so a reloaded window does not fall behind.
  let revision = 0, latest = "";
  function stamp(data) {
    if (data.type !== "state") return data;
    revision = Math.max(revision + 1, Date.now());
    latest = sender;
    return {...data, sender, revision};
  }
  function accept(data) {
    if (data.type === "state") {
      if (data.revision < revision || data.revision === revision && data.sender <= latest) return;
      ({revision, sender: latest} = data);
    }
    receive(data);
  }
  if (!role) {
    const channel = new BroadcastChannel("suada-sync");
    channel.onmessage = ({data}) => accept(data);
    return {send: data => channel.postMessage(stamp(data)), close: () => channel.close()};
  }

  const events = new EventSource("events");
  events.onmessage = ({data}) => accept(JSON.parse(data));
  // A slow network needs only the newest unsent snapshot, in order after the active POST.
  let pending, sending = false;
  async function send(data) {
    if (role !== "controller" || data.type !== "state") return;
    pending = JSON.stringify(stamp(data));
    if (sending) return;
    sending = true;
    try {
      while (pending) {
        const body = pending;
        pending = null;
        const response = await fetch("state", {method: "POST", headers: {"Content-Type": "application/json"}, body});
        if (!response.ok) throw new Error(`Remote control failed (${response.status})`);
      }
    } catch (error) { showError(error); }
    finally { sending = false; }
  }
  return {send, close: () => events.close()};
}
