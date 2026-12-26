import {player, readJSON, showError} from "./viewer.js";

async function start() {
  await player(await readJSON("manifest.json"), {auto: false, playMedia: false});
  const button = document.createElement("button");
  const [leave, join, retry] = /^ja\b/i.test(document.documentElement.lang)
    ? ["自分で操作する", "発表に合わせる", "再接続中 · 合わせるのをやめる"]
    : ["Read independently", "Follow speaker", "Reconnecting · stop following"];
  document.querySelector("nav").prepend(button);
  let following = false, generation = 0, timer, requested;
  function toggle(enabled) {
    following = enabled;
    generation++;
    clearTimeout(timer);
    button.setAttribute("aria-pressed", String(enabled));
    button.textContent = enabled ? leave : join;
    if (enabled) sync(generation);
  }
  async function sync(current) {
    try {
      const target = await readJSON("position");
      if (current !== generation) return;
      requested = target;
      if (target) await Suada.navigate(target);
      button.textContent = leave;
    } catch {
      if (current === generation) button.textContent = retry;
    } finally {
      if (current === generation) timer = setTimeout(() => sync(current), 500);
    }
  }
  button.onclick = () => toggle(!following);
  Suada.on("step", ({key,step}) => {
    if (following && (requested?.key !== key || requested?.step !== step)) toggle(false);
  });
  toggle(false);
}
start().catch(showError);
