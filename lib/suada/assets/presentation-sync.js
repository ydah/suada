import {showError} from "./viewer.js";

export function presentationSync(role, receive) {
  if (!role) {
    const channel = new BroadcastChannel("suada-sync");
    channel.onmessage = ({data}) => receive(data);
    return {send: data => channel.postMessage(data), close: () => channel.close()};
  }

  const events = new EventSource("events");
  const sender = [...crypto.getRandomValues(new Uint32Array(4))].join("-");
  events.onmessage = ({data}) => {
    const message = JSON.parse(data);
    if (message.sender !== sender) receive(message);
  };
  // A slow network needs only the newest unsent snapshot, in order after the active POST.
  let pending, sending = false;
  async function send(data) {
    if (role !== "controller" || data.type !== "state") return;
    pending = JSON.stringify({...data, sender});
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
