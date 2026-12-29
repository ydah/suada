(index, slots, keys, still) => {
  const slide = document.querySelectorAll(".suada-page > .suada-slide")[index];
  const frame = slide.getBoundingClientRect();
  const slotSelector = slots.map(name => ".slot-" + CSS.escape(name)).join(",");
  const modelKeys = new Set(keys);
  const canvas = document.createElement("canvas");
  canvas.width = canvas.height = 1;
  const context = canvas.getContext("2d", {willReadFrequently: true});
  const colors = new Map();
  function rgb(css, base = "white", alpha = 1) {
    const key = [base, css, alpha].join("/");
    if (!colors.has(key)) {
      context.fillStyle = base;
      context.fillRect(0, 0, 1, 1);
      context.globalAlpha = alpha;
      context.fillStyle = css;
      context.fillRect(0, 0, 1, 1);
      context.globalAlpha = 1;
      const [r, g, b] = context.getImageData(0, 0, 1, 1).data;
      colors.set(key, [r, g, b].map(n => n.toString(16).padStart(2, "0")).join("").toUpperCase());
    }
    return colors.get(key);
  }
  function opacity(element) {
    let value = 1;
    for (; element !== slide; element = element.parentElement) value *= getComputedStyle(element).opacity;
    return value;
  }
  const bullets = {disc: "•", circle: "◦", square: "▪"};
  const numbers = {decimal: "arabicPeriod", "lower-alpha": "alphaLcPeriod", "lower-latin": "alphaLcPeriod", "upper-alpha": "alphaUcPeriod",
    "upper-latin": "alphaUcPeriod", "lower-roman": "romanLcPeriod", "upper-roman": "romanUcPeriod"};
  // PowerPoint does not know the generic names of CSS and would show code in a proportional font.
  const fonts = {monospace: "Courier New", "ui-monospace": "Courier New", serif: "Times New Roman", "ui-serif": "Times New Roman",
    "sans-serif": "Arial", "ui-sans-serif": "Arial", "system-ui": "Arial", "-apple-system": "Arial", BlinkMacSystemFont: "Arial"};
  const firstFont = element => getComputedStyle(element).fontFamily.split(",")[0].trim().replace(/^["']|["']$/g, "");
  // The shorthand is empty when CSS also sets, for example, tabular figures.
  const canvasFont = style => `${style.fontStyle} ${style.fontWeight} ${style.fontSize} ${style.fontFamily}`;
  // Measure with the font that PowerPoint will use, or the text boxes would not fit their text.
  const replaced = [slide, ...slide.querySelectorAll("*:not(svg *, math *)")].filter(element => fonts[firstFont(element)])
    .map(element => [element, `"${fonts[firstFont(element)]}", ${getComputedStyle(element).fontFamily}`]);
  for (const [element, families] of replaced) element.style.fontFamily = families;
  // The marker goes on the first text of an item. PowerPoint counts from 1 at the lowest.
  const listed = new Set();
  function marker(el) {
    const item = el.closest("li");
    if (!item || listed.has(item)) return null;
    listed.add(item);
    const style = getComputedStyle(item), type = style.listStyleType, size = parseFloat(style.fontSize);
    if (style.display !== "list-item") return null;
    const color = rgb(getComputedStyle(item, "::marker").color, "#" + background, opacity(item));
    if (bullets[type]) return {color, char: bullets[type], indent: size * 0.9};
    const start = (item.parentElement.start ?? 1) + Array.from(item.parentElement.children).indexOf(item);
    if (!numbers[type] || start < 1) return null;
    context.font = canvasFont(getComputedStyle(item, "::marker"));
    return {color, scheme: numbers[type], start, indent: type === "decimal" ? context.measureText(start + ". ").width : size * (0.8 + 0.6 * String(start).length)};
  }
  const background = rgb(getComputedStyle(slide).backgroundColor, getComputedStyle(slide.parentElement).backgroundColor);
  const fills = [];
  function fill(x, y, width, height, css, alpha) {
    if (width <= 0 || height <= 0 || rgb(css, "white") === "FFFFFF" && rgb(css, "black") === "000000") return;
    const color = rgb(css, "#" + background, alpha), last = fills.at(-1);
    x -= frame.left;
    y -= frame.top;
    // The borders of neighboring table cells become one line.
    if (last?.color === color && last.y === y && last.height === height && Math.abs(last.x + last.width - x) < 1) last.width = x + width - last.x;
    else fills.push({x, y, width, height, color});
  }
  // Components hide the text for screen readers like this.
  const clipped = element => element !== slide && (getComputedStyle(element).clipPath === "inset(50%)" || clipped(element.parentElement));
  for (const element of slide.querySelectorAll("*:not(mark, :not(pre) > code, .suada-mark, svg *, math *, [data-suada-table], [data-suada-table] *)")) {
    const style = getComputedStyle(element);
    const alpha = opacity(element);
    if (style.visibility !== "visible" || !alpha || clipped(element)) continue;
    const {left, top, right, bottom, width, height} = element.getBoundingClientRect();
    const [above, after, below, before] = ["Top", "Right", "Bottom", "Left"].map(side => parseFloat(style[`border${side}Width`]));
    fill(left, top, width, height, style.backgroundColor, alpha);
    fill(left, top, width, above, style.borderTopColor, alpha);
    fill(left, bottom - below, width, below, style.borderBottomColor, alpha);
    fill(left, top, before, height, style.borderLeftColor, alpha);
    fill(right - after, top, after, height, style.borderRightColor, alpha);
  }
  const cells = new Map();
  const sides = ["Top", "Right", "Bottom", "Left"];
  const tables = Array.from(slide.querySelectorAll("[data-suada-table]")).filter(table => getComputedStyle(table).visibility === "visible" && opacity(table)).map(table => {
    const grid = Array.from(table.rows, row => Array.from(row.cells, cell => {
      const style = getComputedStyle(cell), alpha = opacity(cell);
      const filled = [cell, row, row.parentElement, table].map(element => getComputedStyle(element).backgroundColor).find(color => color !== "rgba(0, 0, 0, 0)");
      const borders = sides.map(side => {
        const from = parseFloat(style[`border${side}Width`]) ? style : getComputedStyle(row), width = parseFloat(from[`border${side}Width`]);
        return width ? {width, color: rgb(from[`border${side}Color`], "#" + background, alpha)} : null;
      });
      const entry = {runs: [], leading: null, size: Math.round(parseFloat(style.fontSize) * 75), fill: filled ? rgb(filled, "#" + background, alpha) : null, borders,
        align: {center: "ctr", "-webkit-center": "ctr", right: "r", end: "r", "-webkit-right": "r"}[style.textAlign] ?? "l",
        anchor: {top: "t", bottom: "b"}[style.verticalAlign] ?? "ctr", padding: sides.map(side => parseFloat(style[`padding${side}`]))};
      cells.set(cell, entry);
      return entry;
    }));
    // Both cells at a shared edge must name the same line.
    const share = (a, i, b, j) => { a.borders[i] = b.borders[j] = (a.borders[i]?.width ?? 0) >= (b.borders[j]?.width ?? 0) ? a.borders[i] : b.borders[j]; };
    grid.forEach((row, y) => row.forEach((cell, x) => {
      if (x) share(row[x - 1], 1, cell, 3);
      if (y) share(grid[y - 1][x], 2, cell, 0);
    }));
    const {left, top} = table.rows[0].getBoundingClientRect();
    return {x: left - frame.left, y: top - frame.top, columns: Array.from(table.rows[0].cells, cell => cell.getBoundingClientRect().width),
      rows: grid.map((row, i) => ({height: table.rows[i].getBoundingClientRect().height, cells: row}))};
  });
  const shapes = [];
  const used = new Set();
  function named(key, name) {
    if (!key || used.has(key)) return name;
    used.add(key);
    return "!!" + key;
  }
  // A JPEG file cannot have transparent parts, so this is false as soon as the style can add some.
  function photo(element) {
    if (element.localName !== "img" || !/^data:image\/jpeg|\.jpe?g$/i.test(element.currentSrc.replace(/[?#].*/, ""))) return false;
    const {objectFit, padding} = getComputedStyle(element), {naturalWidth, naturalHeight, clientWidth, clientHeight} = element;
    if (padding !== "0px" || !/fill|cover/.test(objectFit) && Math.abs(clientWidth * naturalHeight / naturalWidth - clientHeight) > 2) return false;
    for (let node = element; node !== slide; node = node.parentElement) {
      const style = getComputedStyle(node);
      if (style.borderRadius !== "0px" || style.opacity !== "1" || ["clipPath", "maskImage", "filter", "transform", "rotate", "scale"].some(name => style[name] !== "none")) return false;
    }
    return true;
  }
  // Text cannot express these, so the caller takes a picture of each.
  const drawn = "img, svg, math";
  const pictures = Array.from(slide.querySelectorAll(drawn)).filter(element => !element.parentElement.closest("svg, math")).flatMap(element => {
    const {left, width, height} = element.getBoundingClientRect();
    if (!width || !height || getComputedStyle(element).visibility !== "visible" || !opacity(element)) return [];
    const key = element.closest("[data-k]")?.dataset.k;
    return [{element, left, width, name: named(modelKeys.has(key) && key, "Picture"), href: element.closest("a[href]")?.getAttribute("href"),
      alt: element.getAttribute("alt") ?? element.getAttribute("aria-label") ?? (element.localName === "math" ? element.textContent.trim() : "")}];
  });
  const walker = document.createTreeWalker(slide, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT);
  const blocks = "p,li,dt,dd,td,th,pre,h1,h2,h3,h4,h5,h6";
  // The text of a grid, a flex box or an absolute position does not flow with the text around it.
  function placed(element, outer) {
    for (; element !== outer; element = element.parentElement) {
      if (getComputedStyle(element).position === "absolute" || /flex|grid/.test(getComputedStyle(element.parentElement).display)) return element;
    }
    return outer;
  }
  // Bold text, code or a link in a paragraph can start a new line and still belongs to it.
  function inline(element, block) {
    for (; block && element !== block; element = element.parentElement) if (!getComputedStyle(element).display.startsWith("inline")) return false;
    return !!block;
  }
  const range = document.createRange();
  const selection = getSelection();
  let previousOwner, previousBlock, highlighted, right, bottom, broken = false, spaced = false, gap = {}, breaks = "", end;
  for (let text; (text = walker.nextNode());) {
    if (text.nodeType === Node.ELEMENT_NODE) {
      broken ||= text.localName === "br";
      const picture = pictures.find(({element}) => element === text);
      if (picture) {
        const block = text.closest(blocks);
        gap = {block, width: picture.width + (gap.block === block ? gap.width : 0), right: picture.left + picture.width};
      }
      continue;
    }
    // The browser can drop the space where a line wraps.
    spaced ||= /^\s/.test(text.data);
    const el = text.parentElement;
    if (el.closest("svg,math,video,audio,script,style") || clipped(el)) continue;
    const slot = slotSelector && el.closest(slotSelector) || el.closest(".suada-code-title, .suada-footer > span");
    const keyed = el.closest("[data-k]:not(.suada-g)");
    const key = keyed && modelKeys.has(keyed.dataset.k) ? keyed.dataset.k : null;
    if (!slot && !key) continue;
    const block = el.closest(blocks);
    const owner = placed(el, key ? keyed : block || slot);
    const style = getComputedStyle(el), tone = el.closest("[data-mark]")?.dataset.mark;
    const marked = tone ? slide.querySelector(`:scope > .suada-mark[data-tone="${tone}"]`) : [el.closest("mark, :not(pre) > code")].find(node => node && getComputedStyle(node).backgroundColor !== "rgba(0, 0, 0, 0)");
    const alpha = opacity(el);
    if (style.visibility !== "visible" || !alpha) continue;
    range.selectNodeContents(text);
    const box = range.getBoundingClientRect();
    const code = block?.localName === "pre";
    if (!box.width || !box.height) {
      if (code) breaks += text.data;
      continue;
    }
    selection.removeAllRanges();
    selection.addRange(range);
    // After a reading, Chrome also returns the text before the selection if the line wraps.
    let value = code ? text.data : block?.querySelector("ruby") ? text.data.replace(/\s+/g, " ") : selection.toString();
    if (!value) continue;
    let shape = shapes.at(-1);
    // PowerPoint has no readings above a word, so they follow it in brackets.
    if (shape && el.closest("rt")) {
      shape.runs.at(-1).text += `（${value.trim()}）`;
      shape.reading = (shape.reading || 0) + box.width * 2 + shape.em * 2;
      // A reading wider than its word leaves room on both sides of it, which is no space in the text.
      end = {right: Infinity, bottom: end.bottom};
      continue;
    }
    if (!shape || owner !== previousOwner || block !== previousBlock || !code && box.top >= bottom && !inline(el, block)) {
      const list = marker(el), {textIndent, paddingLeft} = getComputedStyle(block || owner);
      shape = {cell: cells.get(el.closest("td, th")), before: broken ? "\n" : spaced ? " " : "", name: named(owner !== keyed && getComputedStyle(owner).position === "absolute" ? null : key, "Text " + (shapes.length + 1)), x: box.left - frame.left - (list?.indent || 0), y: box.top - frame.top, marker: list, wrap: false, runs: [],
        leading: parseFloat(getComputedStyle(block || owner).lineHeight) || null, line: range.getClientRects()[0].height,
        rest: code && textIndent.includes("hanging") ? block.getBoundingClientRect().left + block.clientLeft + parseFloat(paddingLeft) + parseFloat(textIndent) - frame.left : 0,
        edge: block && block.getBoundingClientRect().right - parseFloat(getComputedStyle(block).paddingRight) - frame.left, code, em: parseFloat(style.fontSize)};
      if (list && !shape.cell) shape.items = [{shape, item: el.closest("li"), space: 0}];
      shapes.push(shape);
      right = box.right;
      bottom = box.bottom;
      broken = false;
      // The measured box starts at the first visible line.
      value = value.replace(/^\s*\n/, "");
    } else {
      if (!code && box.top >= bottom) {
        shape.wrap ||= !broken;
        if (spaced && !broken && !/\s$/.test(shape.runs.at(-1).text) && !/^\s/.test(value)) value = " " + value;
      }
      value = breaks + value;
      shape.x = Math.min(shape.x, box.left - frame.left);
      shape.y = Math.min(shape.y, box.top - frame.top);
      right = Math.max(right, box.right);
      bottom = Math.max(bottom, box.bottom);
    }
    shape.width = right - frame.left - shape.x;
    shape.height = bottom - frame.top - shape.y;
    shape.wrap ||= new Set(Array.from(range.getClientRects(), line => line.top)).size > value.split("\n").length;
    const lines = range.getClientRects();
    // Code can also wrap between two tokens.
    if (code && shape.runs.length && lines[0].top >= end.bottom - 1 && !/^\s*\n/.test(value) && !/\n\s*$/.test(shape.runs.at(-1).text)) shape.wrap = true;
    // The margin or the frame of an element, such as a key, also moves the text after it. A highlight shows where it ends.
    if (!code && !marked && !highlighted && !gap.block && !el.closest("ruby") && shape.runs.length && lines[0].top < end.bottom && lines[0].left - end.right > 2) gap = {block, width: lines[0].left - end.right};
    end = lines[lines.length - 1];
    // Leave room for a formula or an icon in the middle of a line.
    if (gap.block && gap.block === block && (shape.runs.length || shape.wrap && range.getClientRects()[0].left >= gap.right - 1)) {
      context.font = canvasFont(style);
      value = "\u00A0".repeat(Math.round(gap.width / context.measureText("\u00A0").width)) + value;
    }
    gap = {};
    breaks = "";
    if (broken) value = "\n" + value;
    broken = false;
    // PowerPoint shrinks shifted text itself, so give it the size of the surrounding text.
    const shifted = el.closest("sub, sup");
    const run = {
      text: value, size: Math.round(parseFloat(shifted ? getComputedStyle(shifted.parentElement).fontSize : style.fontSize) * 75),
      baseline: shifted && (shifted.localName === "sup" ? 30000 : -25000),
      font: firstFont(el),
      color: rgb(style.color, "#" + background, alpha), bold: Number(style.fontWeight) > 500,
      italic: style.fontStyle !== "normal", underline: style.textDecorationLine.includes("underline"),
      strike: !!el.closest("del") || style.textDecorationLine.includes("line-through"), href: el.closest("a[href]")?.getAttribute("href"), highlight: marked && rgb(getComputedStyle(marked).backgroundColor, "#" + background)
    };
    // Compared code has an element for every letter.
    const last = shape.runs.at(-1);
    if (last && JSON.stringify({...last, text: ""}) === JSON.stringify({...run, text: ""})) last.text += value;
    else shape.runs.push(run);
    previousOwner = owner;
    previousBlock = block;
    spaced = /\s$/.test(text.data);
    highlighted = marked;
  }
  selection.removeAllRanges();
  for (const {runs} of shapes) runs.at(-1).text = runs.at(-1).text.replace(/\n$/, "");
  for (const shape of shapes.filter(shape => shape.reading)) {
    shape.wrap ||= shape.x + shape.width + shape.reading > shape.edge;
    shape.width = shape.wrap ? Math.max(shape.width, shape.edge - shape.x) : shape.width + shape.reading;
  }
  for (const {cell, before, runs, wrap, leading} of shapes.filter(shape => shape.cell)) {
    if (wrap) cell.leading = leading;
    const space = before === " " && (/\s$/.test(cell.runs.at(-1)?.text) || /^\s/.test(runs[0].text));
    if (cell.runs.length && !space) runs[0].text = before + runs[0].text;
    cell.runs.push(...runs);
  }
  // CSS draws the line numbers and the signs of a comparison. Boxes of their own keep them out of copied code.
  for (const line of slide.querySelectorAll(".suada-code-line")) {
    const style = getComputedStyle(line, "::before"), alpha = opacity(line) * style.opacity, [box] = line.getClientRects();
    const text = style.content.match(/^"(.*)"$/)?.[1].trim();
    if (!text || style.visibility !== "visible" || !alpha || !box) continue;
    context.font = canvasFont(style);
    const {width, fontBoundingBoxAscent, fontBoundingBoxDescent} = context.measureText(text), height = fontBoundingBoxAscent + fontBoundingBoxDescent;
    const space = ["right", "end"].includes(style.textAlign) ? parseFloat(style.width) - width || 0 : 0;
    shapes.push({
      name: "Text " + (shapes.length + 1), x: box.left - frame.left + space, y: box.top - frame.top + (box.height - height) / 2, width, height, marker: null, leading: null, wrap: false,
      runs: [{text, size: Math.round(parseFloat(style.fontSize) * 75), font: firstFont(line), color: rgb(style.color, "#" + background, alpha),
        bold: Number(style.fontWeight) > 500, italic: false, underline: false, strike: false, highlight: null}]
    });
  }
  // The items of a list share a box, so that the rest moves along when someone adds a line.
  const outer = item => item.parentElement.closest("li");
  const root = item => outer(item) ? root(outer(item)) : item.parentElement;
  const depth = item => outer(item) ? depth(outer(item)) + 1 : 0;
  const top = shape => shape.y - (shape.leading - shape.line) / 2;
  // The Morph transition moves each item with a key by itself.
  const joins = shape => shape.items && shape.leading && !(still ? /^!![^~]/ : /^!!/).test(shape.name);
  for (const shape of shapes.splice(0)) {
    const list = shapes.length && joins(shapes.at(-1)) && joins(shape) ? shapes.at(-1).items : null, last = list?.at(-1);
    if (last && root(last.item) === root(shape.items[0].item)) {
      const {height, line, leading} = last.shape, space = top(shape) - top(last.shape) - leading * (Math.round((height - line) / leading) + 1);
      if (space > -1 && space < leading * 1.5) {
        list.push({...shape.items[0], space: Math.max(0, space)});
        continue;
      }
    }
    shapes.push(shape);
  }
  // A substituted font may be wider than the measured line. Some viewers ignore the instruction not to wrap.
  const roomy = shape => shape.width * 1.1 + (shape.marker?.indent || 0);
  for (const shape of shapes) {
    if (shape.items?.length > 1) {
      const parts = shape.items.map(({shape}) => shape), left = Math.min(...parts.map(({x}) => x));
      shape.wrap = parts.some(({wrap}) => wrap);
      shape.width = Math.max(...parts.map(part => part.x - left + (shape.wrap ? Math.min(roomy(part), part.edge - part.x) : roomy(part))));
      shape.height = parts.at(-1).y + parts.at(-1).height - shape.y;
    } else if (!shape.wrap) shape.width = roomy(shape);
    // Less than a letter of room keeps a full line from losing its last letter.
    else if (!shape.code) shape.width += Math.max(0, Math.min(shape.edge - shape.x - shape.width, shape.em / 2));
    else {
      shape.width = shape.edge - shape.x;
      shape.hanging = Math.max(0, shape.rest - shape.x);
    }
  }
  // Like CSS, viewers put half of the extra line height above the first line.
  for (const shape of shapes) {
    if (!(shape.items?.length > 1) && !shape.wrap && !shape.runs.some(run => run.text.includes("\n"))) shape.leading = null;
    if (shape.leading) shape.y -= (shape.leading - shape.line) / 2;
  }
  for (const shape of shapes.filter(shape => shape.items)) {
    const left = Math.min(...shape.items.map(({shape}) => shape.x)), counts = new Map();
    shape.paragraphs = shape.items.map(({shape: {x, marker, leading, runs}, item, space}) => {
      // PowerPoint counts on while the first number stays the same.
      const count = counts.get(item.parentElement), first = count && count.next === marker.start ? count.first : marker.start;
      counts.set(item.parentElement, {first, next: marker.start + 1});
      return {marker: {...marker, start: first}, margin: x - left + marker.indent, level: Math.min(depth(item), 8), leading, space, runs};
    });
    shape.x = left;
    delete shape.items;
  }
  slide.dataset.suadaMeasured = "";
  return {page: {pageX: frame.left + scrollX, pageY: frame.top + scrollY, width: frame.width, height: frame.height}, background, fills, tables, shapes: shapes.filter(shape => !shape.cell), pictures: pictures.map(({element, name, href, alt}) => {
    const {left, top, right, bottom} = element.getBoundingClientRect();
    // Without transparency, a pixel that the picture covers in part would show as a dark edge.
    const jpeg = photo(element), [start, end] = jpeg ? [Math.ceil, Math.floor] : [Math.floor, Math.ceil];
    const x = Math.max(start(left), frame.left), y = Math.max(start(top), frame.top);
    const width = Math.min(end(right), frame.right) - x, height = Math.min(end(bottom), frame.bottom) - y;
    element.dataset.suadaPicture = "";
    return {name, href, alt, jpeg, x: x - frame.left, y: y - frame.top, width, height, pageX: x + scrollX, pageY: y + scrollY};
  }).filter(({width, height}) => width > 0 && height > 0)};
}
