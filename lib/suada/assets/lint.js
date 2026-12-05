const segmenter = new Intl.Segmenter(undefined, {granularity: "word"});
const rgb = color => color.startsWith("rgb") ? color.match(/[\d.]+/g)?.map(Number) : null;
function luminance(color) {
  return color.slice(0, 3).map(value => {
    const channel = value / 255;
    return channel <= 0.04045 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4;
  }).reduce((sum, value, index) => sum + value * [0.2126, 0.7152, 0.0722][index], 0);
}
function contrast(element, style) {
  const color = rgb(style.color);
  if (!color || color[3] < 1) return null;
  for (let parent = element; parent; parent = parent.parentElement) {
    const fill = getComputedStyle(parent);
    if (fill.backgroundImage !== "none") return null;
    const background = rgb(fill.backgroundColor);
    if (!background || background[3] === 0) continue;
    if (background[3] < 1) return null;
    const values = [luminance(color), luminance(background)];
    return (Math.max(...values) + 0.05) / (Math.min(...values) + 0.05);
  }
  return null;
}

const fonts = [...document.fonts];
const results = [];
for (const slide of document.querySelectorAll(".suada-page > .suada-slide")) {
  const position = {slide: Number(slide.dataset.slideIndex) + 1, key: slide.dataset.slideKey, step: Number(slide.dataset.step)};
  const seen = new Set();
  function report(rule, message, source = slide) {
    if (seen.has(rule)) return;
    seen.add(rule);
    const line = Number(source.closest("[data-suada-line]")?.dataset.suadaLine) || null;
    results.push({...position, line, rule, message});
  }
  const frame = slide.getBoundingClientRect();
  for (const element of slide.querySelectorAll("[class]")) {
    const name = [...element.classList].find(value => value.startsWith("slot-") || value === "suada-mark" || value === "suada-call");
    if (!name || !element.getClientRects().length) continue;
    const box = element.getBoundingClientRect();
    const excess = Math.max(frame.left - box.left, frame.top - box.top, box.right - frame.right, box.bottom - frame.bottom);
    if (excess > 1) report("overflow", `${name} overflows by ${Math.ceil(excess)}px`, element);
  }
  const missing = slide.querySelector("img:not([alt]), img[alt='']");
  if (missing) report("missing-alt", "image is missing alternative text", missing);
  const words = [...segmenter.segment(slide.textContent)].filter(word => word.isWordLike).length;
  if (words > 80) report("word-count", `step contains ${words} words`);
  const glyphs = slide.querySelectorAll(".suada-g").length;
  if (glyphs > 500) report("heavy-motion", `step contains ${glyphs} motion glyphs`);
  for (const element of slide.querySelectorAll("*")) {
    if (![...element.childNodes].some(node => node.nodeType === Node.TEXT_NODE && node.textContent.trim())) continue;
    if (!element.getClientRects().length) continue;
    const style = getComputedStyle(element);
    if (style.visibility !== "visible") continue;
    const size = Number.parseFloat(style.fontSize);
    if (size < 24 * width / 1280) report("min-font-size", `text is ${size}px at ${width}px canvas width`, element);
    const ratio = contrast(element, style);
    if (ratio !== null && ratio < 4.5) report("contrast", `text contrast is ${ratio.toFixed(2)}:1`, element);
    const family = style.fontFamily.split(",")[0].trim().replace(/^["']|["']$/g, "");
    const faces = fonts.filter(font => font.family.replace(/^["']|["']$/g, "") === family);
    if (faces.some(font => font.status === "error") && !faces.some(font => font.status === "loaded")) {
      report("font-not-loaded", `font '${family}' did not load`, element);
    }
  }
}
results;
