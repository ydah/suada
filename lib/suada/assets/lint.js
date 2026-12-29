const segmenter = new Intl.Segmenter(undefined, {granularity: "word"});
function rgb(color) {
  const values = color.match(/^(?:rgba?|color)\((?:srgb )?([\d.e\-, /]+)\)$/)?.[1].match(/[\d.e-]+/g).map(Number);
  return values && color.startsWith("color") ? values.map((value, index) => index < 3 ? value * 255 : value) : values;
}
function luminance(color) {
  return color.slice(0, 3).map(value => {
    const channel = value / 255;
    return channel <= 0.04045 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4;
  }).reduce((sum, value, index) => sum + value * [0.2126, 0.7152, 0.0722][index], 0);
}
// Marks and code plates lie behind the text as children of the slide, so they are not among its ancestors.
function backdrops(element, slide, decorations) {
  const nodes = [];
  for (let node = element; node; node = node.parentElement) {
    if (node === slide && decorations.length) {
      const text = element.getClientRects()[0];
      const covers = box => box.left < text.left + 1 && box.right > text.right - 1 && box.top < text.bottom && box.bottom > text.top;
      nodes.push(...decorations.filter(item => covers(item.getBoundingClientRect())));
    }
    nodes.push(node);
  }
  return nodes;
}
const photos = new Map();
const photoURL = style => /^url\("([^"]+)"\)$/.exec(style.backgroundImage)?.[1];
// Call this before inspectSlide, so that it can read the pixels of the background images.
export async function loadPhotos(slides) {
  for (const url of new Set(slides.map(slide => photoURL(getComputedStyle(slide))))) {
    if (!url || photos.has(url)) continue;
    const image = new Image();
    image.src = url;
    await image.decode().then(() => photos.set(url, image), () => {});
  }
}
// The ratio that three quarters of the pixels behind the text reach.
function photoContrast(color, element, style, slide) {
  const fill = getComputedStyle(slide), image = photos.get(photoURL(fill)), base = rgb(fill.backgroundColor);
  const dim = slide.hasAttribute("data-dim-background");
  const painted = ["::before", "::after"].some(side => !["none", "normal"].includes(getComputedStyle(slide, side).content));
  if (!image?.naturalWidth || !base || base[3] < 1 || fill.backgroundSize !== "cover" || painted || !dim && fill.boxShadow !== "none" || style.textShadow !== "none") return null;
  const frame = slide.getBoundingClientRect();
  const scale = Math.max(frame.width / image.naturalWidth, frame.height / image.naturalHeight);
  const left = frame.left + (frame.width - image.naturalWidth * scale) / 2, top = frame.top + (frame.height - image.naturalHeight * scale) / 2;
  const range = document.createRange();
  range.selectNodeContents(element);
  const context = new OffscreenCanvas(64, 16).getContext("2d", {willReadFrequently: true});
  const ink = luminance(color), ratios = [];
  for (const box of range.getClientRects()) {
    if (!box.width || !box.height) continue;
    context.fillStyle = fill.backgroundColor;
    context.fillRect(0, 0, 64, 16);
    context.drawImage(image, (box.left - left) / scale, (box.top - top) / scale, box.width / scale, box.height / scale, 0, 0, 64, 16);
    const {data} = context.getImageData(0, 0, 64, 16);
    for (let i = 0; i < data.length; i += 4) {
      const back = luminance([data[i], data[i + 1], data[i + 2]].map(value => dim ? value * .35 : value));
      ratios.push((Math.max(ink, back) + 0.05) / (Math.min(ink, back) + 0.05));
    }
  }
  return ratios.sort((a, b) => a - b)[Math.floor(ratios.length / 4)] ?? null;
}
function contrast(element, style, slide, decorations) {
  const color = rgb(style.color);
  if (!color || color[3] < 1 || element.closest('.suada-shape[data-style="solid"]')) return null;
  for (const parent of backdrops(element, slide, decorations)) {
    const fill = getComputedStyle(parent);
    if (parent === slide && photoURL(fill) && Number(fill.opacity) === 1) return {ratio: photoContrast(color, element, style, slide), photo: true};
    if (fill.backgroundImage !== "none" || Number(fill.opacity) < 1 || fill.mixBlendMode !== "normal" || fill.filter !== "none") return null;
    const background = rgb(fill.backgroundColor);
    if (!background || background[3] === 0) continue;
    if (background[3] < 1) return null;
    const values = [luminance(color), luminance(background)];
    return {ratio: (Math.max(...values) + 0.05) / (Math.min(...values) + 0.05)};
  }
  return null;
}

export function inspectSlide(slide, width, projection = {}, detailed = false) {
  const fonts = [...document.fonts];
  const results = [];
  const position = {slide: Number(slide.dataset.slideIndex) + 1, key: slide.dataset.slideKey, step: Number(slide.dataset.step)};
  const frame = slide.getBoundingClientRect();
  const zoom = frame.width / width || 1;
  const targets = [...slide.querySelectorAll("*")];
  const indices = new Map(targets.map((node, i) => [node, i]));
  const seen = new Set();
  function report(rule, message, source = slide, status = "fail", values = {}, box = source.getBoundingClientRect()) {
    if (!detailed && (seen.has(rule) || status !== "fail")) return;
    seen.add(rule);
    const line = Number(source.closest("[data-suada-line]")?.dataset.suadaLine) || null;
    const slot = [...(source.closest('[class*="slot-"]')?.classList || [])].find(name => name.startsWith("slot-"))?.slice(5);
    const rect = {x: (box.left - frame.left) / zoom, y: (box.top - frame.top) / zoom,
      width: box.width / zoom, height: box.height / zoom};
    results.push({...position, line, slot, target: indices.get(source) ?? -1, rect, rule, status, message, ...values});
  }
  const past = (box, clip = frame) => Math.max(clip.left - box.left, clip.top - box.top, box.right - clip.right, box.bottom - clip.bottom) / zoom;
  function clipped(element) {
    for (let node = element; node !== slide; node = node.parentElement) {
      const css = getComputedStyle(node);
      if (css.overflowX !== "visible" || css.overflowY !== "visible") return true;
    }
    return false;
  }
  function boundary(element, box, name, clip = frame) {
    const excess = past(box, clip);
    if (excess > 1 || detailed) report("overflow", `${name} overflows by ${Math.ceil(Math.max(0, excess))}px`,
      element, excess > 1 ? "fail" : "pass", {excess: Math.max(0, excess)}, box);
    const camera = projection.camera;
    if (camera && box.right > frame.left + camera.x * zoom && box.left < frame.left + (camera.x + camera.width) * zoom &&
      box.bottom > frame.top + camera.y * zoom && box.top < frame.top + (camera.y + camera.height) * zoom) {
      report("reserved-area", `${name} overlaps the speaker video`, element, "fail", {}, box);
    }
    if (projection.reservedBottom && box.bottom > frame.bottom - projection.reservedBottom * zoom) {
      report("reserved-area", `${name} overlaps the reserved area`, element, "fail", {}, box);
    }
  }
  for (const element of slide.querySelectorAll("[class]")) {
    const name = [...element.classList].find(value => value.startsWith("slot-") || value === "suada-mark" || value === "suada-call");
    if (name && element.getClientRects().length) boundary(element, element.getBoundingClientRect(), name);
  }
  for (const media of slide.querySelectorAll('.suada-fit > :is([class="slot-image"], [class="slot-media"]) > :is(img, video):not([style]), .suada-fit > [class="slot-image"] > :is(a, figure) > img:not([style])')) {
    const box = media.getBoundingClientRect();
    const height = box.height / zoom;
    const row = [...media.parentElement.children].map(item => item.getBoundingClientRect());
    const span = Math.max(...row.map(item => item.right)) - Math.min(...row.map(item => item.left));
    // Images that fill the width of their slot are small because of their shape, not because of the text above them.
    if (box.height < frame.height / 6 && height < (media.naturalHeight ?? media.videoHeight) &&
      span < media.parentElement.getBoundingClientRect().width - 1) {
      report("overflow", `text leaves only ${Math.floor(height)}px of height for the ${media.localName === "img" ? "image" : "video"}`, media);
    }
  }
  for (const image of slide.querySelectorAll("img:not([alt]), img[alt='']:not(.suada-logo)")) {
    report("missing-alt", "image is missing alternative text", image);
  }
  for (const image of slide.querySelectorAll("img[alt]")) {
    const alt = image.getAttribute("alt");
    if (/^bg( |$)|(^| )(w|h|width|height):\d/.test(alt)) {
      report("missing-alt", `image description '${alt}' contains Marp keywords, which have no effect`, image, "fail",
        {help: 'write ![Chart](chart.png){width=50%} to set a size, or <!-- {"background":"photo.jpg"} --> for a background'});
    }
  }
  for (const text of slide.querySelectorAll("p:not(li p, blockquote p, dd p)")) {
    const [marker] = text.textContent.match(/^\s*(notes?:|\?\?\?|\^(?=\s))/i) ?? [];
    if (marker) report("visible-note", `the audience can see the text after '${marker.trim()}'`, text);
  }
  for (const text of slide.querySelectorAll("p, h1, h2, h3, h4, h5, h6")) {
    if (text.querySelector("code")) continue;
    const markup = text.textContent.trim().match(/^(?:--|\. \. \.|::\w+::)$|^\[fit\]|\{\{<.*?>\}\}|\{[.#][\w-][^{}]*\}$|\[\^[\w-]+\]|!\[[^\]]*\]\([^)]+\)|\{(?:width|height)=[^{}]*\}/)?.[0];
    if (!markup) continue;
    const help = markup.startsWith("{{") ? "write what it stands for" : markup.startsWith("![") ? "write %20 for each space in the file name, as in ![Chart](my%20chart.png)" :
      /^\{(width|height)/.test(markup) ? "put it right after the image, without a space, as in ![Chart](chart.png){width=50%}" : markup.startsWith("{") ? 'remove it, or set a layout such as <!-- {"layout":"center"} -->' :
      markup === "[fit]" ? "remove it" : markup.startsWith("[^") ? `write the footnote as ${markup}: Text on the same slide` : markup.startsWith("::") ? 'set <!-- {"layout":"columns"} --> and put the content in ::: {slot=left} and ::: {slot=right}' : "write +++ {carry} for a new step or --- for a new slide";
    report("visible-markup", `the audience can see '${markup}'`, text, "fail", {help});
  }
  const side = (node, other) => node.className.match(/slot-(\w+)/)?.[1] ?? other;
  for (const left of slide.querySelectorAll(".suada-columns > div > :is(.slot-left, .slot-middle), .suada-compare > div:first-child")) {
    const right = left.nextElementSibling;
    if (!right) continue;
    const edge = right.getBoundingClientRect().left;
    const reach = node => (node.getBoundingClientRect().right - edge) / zoom;
    const widest = [...left.querySelectorAll(":not(table, thead, tbody, tr)")].filter(node => !clipped(node)).reduce((a, b) => a && reach(a) >= reach(b) ? a : b, null);
    if (widest && reach(widest) > 1) report("overflow", `the ${side(left, "left")} side covers the ${side(right, "right")} side by ${Math.ceil(reach(widest))}px`, widest, "fail",
      {help: `shorten the content of the ${side(left, "left")} side or put it on its own slide`});
  }
  // The segmenter splits off each Japanese particle, which gives about 1.3 times the words of the same text in English.
  const count = element => [...segmenter.segment(element.textContent)].filter(word => word.isWordLike && !/^[ぁ-ん]$/.test(word.segment)).length;
  // The tables of line charts and flowcharts are there for screen readers only.
  const words = [...slide.querySelectorAll(".suada-line > table, .suada-flowchart > table")].reduce((sum, table) => sum - count(table), count(slide));
  if (words > 80) report("word-count", `step contains ${words} words`);
  const glyphs = slide.querySelectorAll(".suada-g").length;
  if (detailed) {
    const keyedElements = slide.querySelectorAll("[data-k]").length;
    report("motion-workload", `${keyedElements} keyed elements, ${glyphs} motion glyphs`, slide, "pass", {keyedElements, glyphs});
  }
  if (glyphs > 500) report("heavy-motion", `step contains ${glyphs} motion glyphs`);
  let farthest = null;
  const footer = slide.querySelector(":scope > .suada-footer");
  const labels = [...(footer?.children ?? [])].map(label => label.getBoundingClientRect()).filter(box => box.width);
  const decorations = ["mark", "plate"].flatMap(name => [...slide.querySelectorAll(`:scope > .suada-${name}`)]);
  const covers = (a, b) => Math.min(a.right, b.right) - Math.max(a.left, b.left) > 2 * zoom && Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top) > 2 * zoom;
  for (const element of targets) {
    if (![...element.childNodes].some(node => node.nodeType === Node.TEXT_NODE && node.textContent.trim())) continue;
    if (!element.getClientRects().length) continue;
    const style = getComputedStyle(element);
    if (style.visibility !== "visible") continue;
    if (detailed || projection.reservedBottom) {
      const clip = {left: frame.left, right: frame.right, top: frame.top, bottom: frame.bottom};
      for (let parent = element; parent !== slide; parent = parent.parentElement) {
        const css = getComputedStyle(parent);
        if (css.overflowX === "visible" && css.overflowY === "visible") continue;
        const box = parent.getBoundingClientRect();
        if (css.overflowX !== "visible" && parent.scrollWidth > parent.clientWidth) {
          clip.left = Math.max(clip.left, box.left);
          clip.right = Math.min(clip.right, box.right);
        }
        if (css.overflowY !== "visible" && parent.scrollHeight > parent.clientHeight) {
          clip.top = Math.max(clip.top, box.top);
          clip.bottom = Math.min(clip.bottom, box.bottom);
        }
      }
      const range = document.createRange();
      for (const node of element.childNodes) {
        if (node.nodeType !== Node.TEXT_NODE || !node.textContent.trim()) continue;
        range.selectNodeContents(node);
        for (const box of range.getClientRects()) boundary(element, box, "text", clip);
      }
    } else if (!seen.has("overflow") && past(element.getBoundingClientRect()) > 1 && !clipped(element)) {
      const range = document.createRange();
      range.selectNodeContents(element);
      for (const box of range.getClientRects()) if (past(box) > Math.max(1, farthest ? past(farthest.box) : 0)) farthest = {element, box};
    }
    if (labels.length && !footer.contains(element)) {
      const range = document.createRange();
      range.selectNodeContents(element);
      const hit = [...range.getClientRects()].find(box => labels.some(label => covers(box, label)));
      if (hit) report("overflow", "text overlaps the footer or page number", element, "fail", {}, hit);
    }
    // Subscripts, superscripts and readings are smaller by design, so judge them by their base size.
    const size = Number.parseFloat(getComputedStyle(element.closest("math, ruby") ?? element).fontSize);
    report("min-font-size", `text is ${size}px at ${width}px canvas width`, element,
      size < 24 * width / 1280 ? "fail" : "pass", {fontPx: size, projectedFontPx: size * (projection.scale ?? 1)});
    const {ratio = null, photo = false} = contrast(element, style, slide, decorations) ?? {};
    report("contrast", ratio === null ? "check contrast by eye" : `text contrast is ${ratio.toFixed(2)}:1${photo ? " on part of the photo" : ""}`, element,
      ratio === null ? "unknown" : ratio < (photo ? 3 : 4.5) ? "fail" : "pass", photo ? {ratio, help: 'add "dim":true next to "background" to darken the photo'} : {ratio});
    const family = style.fontFamily.split(",")[0].trim().replace(/^["']|["']$/g, "");
    const faces = fonts.filter(font => font.family.replace(/^["']|["']$/g, "") === family);
    if (faces.some(font => font.status === "error") && !faces.some(font => font.status === "loaded")) {
      report("font-not-loaded", `font '${family}' did not load`, element);
    }
  }
  if (farthest) boundary(farthest.element, farthest.box, "text");
  return results;
}
