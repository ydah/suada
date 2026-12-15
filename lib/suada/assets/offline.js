async (index, step, key) => {
  const errors = [], links = [];
  const load = async () => {
    while (!window.suadaTimeline) {
      const error = document.querySelector("#error:not([hidden])");
      if (error) throw new Error(error.textContent);
      await new Promise(requestAnimationFrame);
    }
    await window.suadaTimeline.show(index, step);
    const root = document.querySelector("#stage .suada-host").shadowRoot;
    const slide = root.querySelector(".suada-slide");
    if (slide?.dataset.slideKey !== key || Number(slide.dataset.step) !== step) throw new Error("unexpected slide or step");
    if (!root.querySelector("link[rel='stylesheet']")?.sheet) errors.push("unavailable stylesheet");
    for (const link of slide.querySelectorAll("a[href]")) {
      if (/^https?:|^\/\//i.test(link.getAttribute("href"))) links.push(link.href);
    }
    const loads = [];
    function image(src, kind) {
      const img = new Image();
      img.src = src;
      loads.push(img.decode().catch(() => errors.push(kind + " cannot decode " + (src.startsWith("data:") ? "embedded asset" : src))));
    }
    for (const img of slide.querySelectorAll("img")) image(img.currentSrc || img.src, "image");
    const backgrounds = new Set();
    for (const element of [slide, ...slide.querySelectorAll("*")]) {
      for (const url of getComputedStyle(element).backgroundImage.matchAll(/url\("([^"]+)"\)/g)) backgrounds.add(url[1]);
    }
    for (const url of backgrounds) image(url, "background");
    for (const media of slide.querySelectorAll("audio,video")) {
      if (media.poster || media.dataset.poster) image(media.poster || media.dataset.poster, "poster");
      for (const track of media.querySelectorAll("track")) {
        if (track.readyState === 2) continue;
        if (track.readyState === 3) { errors.push("captions unavailable"); continue; }
        loads.push(new Promise(resolve => {
          track.onload = resolve;
          track.onerror = () => { errors.push("captions unavailable"); resolve(); };
          track.track.mode = "hidden";
        }));
      }
      media.pause();
      if (media.readyState || media.error) {
        if (media.error) errors.push(media.localName + " unavailable");
        continue;
      }
      loads.push(new Promise(resolve => {
        media.onloadedmetadata = resolve;
        media.onerror = () => { errors.push(media.localName + " unavailable"); resolve(); };
        media.preload = "metadata";
        media.load();
      }));
    }
    await Promise.all([document.fonts.ready, ...loads]);
    for (const font of document.fonts) if (font.status === "error") errors.push("font " + font.family + " unavailable");
  };
  let timer;
  try {
    await Promise.race([load(), new Promise((_, reject) => {
      timer = setTimeout(() => reject(new Error("timed out waiting for resources")), 4000);
    })]);
  } catch (error) { errors.push(error.message); }
  finally { clearTimeout(timer); }
  return {errors, links};
}
