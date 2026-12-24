(index, slots, keys) => {
  const slide = document.querySelectorAll(".suada-page > .suada-slide")[index];
  const frame = slide.getBoundingClientRect();
  const slotSelector = slots.map(name => ".slot-" + CSS.escape(name)).join(",");
  const modelKeys = new Set(keys);
  const canvas = document.createElement("canvas");
  canvas.width = canvas.height = 1;
  const context = canvas.getContext("2d", {willReadFrequently: true});
  const colors = new Map();
  function rgb(css, base = "white") {
    const key = base + "/" + css;
    if (!colors.has(key)) {
      context.fillStyle = base;
      context.fillRect(0, 0, 1, 1);
      context.fillStyle = css;
      context.fillRect(0, 0, 1, 1);
      const [r, g, b] = context.getImageData(0, 0, 1, 1).data;
      colors.set(key, [r, g, b].map(n => n.toString(16).padStart(2, "0")).join("").toUpperCase());
    }
    return colors.get(key);
  }
  const background = rgb(getComputedStyle(slide).backgroundColor, getComputedStyle(slide.parentElement).backgroundColor);
  const shapes = [];
  const used = new Set();
  const walker = document.createTreeWalker(slide, NodeFilter.SHOW_TEXT);
  const range = document.createRange();
  const selection = getSelection();
  let previousOwner, previousBlock, right, bottom;
  for (let text; (text = walker.nextNode());) {
    const el = text.parentElement;
    if (el.closest("svg,math,video,audio,script,style,[aria-hidden='true']")) continue;
    const slot = slotSelector && el.closest(slotSelector);
    const keyed = el.closest("[data-k]:not(.suada-g)");
    const key = keyed && modelKeys.has(keyed.dataset.k) ? keyed.dataset.k : null;
    if (!slot && !key) continue;
    const block = el.closest("p,li,td,th,pre,h1,h2,h3,h4,h5,h6");
    const owner = key ? keyed : block || slot;
    const style = getComputedStyle(el), marked = el.closest("mark");
    if (style.visibility !== "visible") continue;
    range.selectNodeContents(text);
    const box = range.getBoundingClientRect();
    if (!box.width || !box.height) continue;
    selection.removeAllRanges();
    selection.addRange(range);
    const value = selection.toString();
    if (!value) continue;
    let shape = shapes.at(-1);
    if (!shape || owner !== previousOwner || block !== previousBlock || box.top >= bottom) {
      const name = key && !used.has(key) ? "!!" + key : "Text " + (shapes.length + 1);
      if (key) used.add(key);
      shape = {name, x: box.left - frame.left, y: box.top - frame.top, runs: []};
      shapes.push(shape);
      right = box.right;
      bottom = box.bottom;
    } else {
      shape.x = Math.min(shape.x, box.left - frame.left);
      shape.y = Math.min(shape.y, box.top - frame.top);
      right = Math.max(right, box.right);
      bottom = Math.max(bottom, box.bottom);
    }
    shape.width = right - frame.left - shape.x;
    shape.height = bottom - frame.top - shape.y;
    shape.runs.push({
      text: value, size: Math.round(parseFloat(style.fontSize) * 75),
      font: style.fontFamily.split(",")[0].trim().replace(/^["']|["']$/g, ""),
      color: rgb(style.color, "#" + background), bold: Number(style.fontWeight) >= 600,
      italic: style.fontStyle !== "normal", underline: style.textDecorationLine.includes("underline"),
      strike: !!el.closest("del"), href: el.closest("a[href]")?.getAttribute("href"), highlight: marked && rgb(getComputedStyle(marked).backgroundColor, "#" + background)
    });
    previousOwner = owner;
    previousBlock = block;
  }
  selection.removeAllRanges();
  return {background, shapes};
}
