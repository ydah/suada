'use strict';

const host = acquireVsCodeApi();
const canvas = document.querySelector('main');
const root = canvas.attachShadow({ mode: 'closed' });
const style = document.createElement('style');
const content = document.createElement('div');
root.append(style, content);
const tags = new Set(('section article header footer main aside nav figure figcaption h1 h2 h3 h4 h5 h6 p ul ol li ' +
  'dl dt dd blockquote pre code span div strong em b i u s del sub sup small mark br hr table thead tbody tfoot tr td th ' +
  'img video audio source kbd samp var time details summary').split(' '));

function safeNode(node, assets) {
  if (node.nodeType === Node.TEXT_NODE) return document.createTextNode(node.textContent);
  if (node.nodeType !== Node.ELEMENT_NODE) return document.createDocumentFragment();
  const tag = node.localName;
  if (['script', 'style', 'iframe', 'object', 'template', 'link', 'meta'].includes(tag)) return document.createDocumentFragment();
  const copy = tags.has(tag) ? document.createElement(tag) : document.createElement('span');
  for (const attr of node.attributes) {
    if (['class', 'id', 'alt', 'title', 'role', 'lang', 'dir', 'colspan', 'rowspan', 'style'].includes(attr.name) || /^(data|aria)-/.test(attr.name)) {
      copy.setAttribute(attr.name, attr.value);
    } else if (['src', 'poster'].includes(attr.name) && Object.hasOwn(assets, attr.value)) {
      copy.setAttribute(attr.name, assets[attr.value]);
    }
  }
  for (const child of node.childNodes) copy.appendChild(safeNode(child, assets));
  return copy;
}

let generation = 0;
const seek = document.querySelector('#seek'), status = document.querySelector('#status');

function render(html, assets) {
  const template = document.createElement('template');
  template.innerHTML = html;
  content.replaceChildren();
  for (const child of template.content.childNodes) content.appendChild(safeNode(child, assets));
}

function fit() {
  canvas.style.transform = `scale(${Math.min(innerWidth / canvas.offsetWidth, innerHeight / canvas.offsetHeight)})`;
}
window.addEventListener('resize', fit);
window.addEventListener('message', event => {
  if (event.data.generation < generation) return;
  generation = event.data.generation;
  const slide = event.data.slide;
  status.replaceChildren();
  if (!slide && content.firstElementChild) {
    status.textContent = 'Fix the deck diagnostics to update this step.';
    return;
  }
  seek.disabled = true;
  seek.value = 100;
  seek.oninput = null;
  content.replaceChildren();
  if (!slide) {
    style.textContent = '';
    canvas.style.cssText = '';
    content.textContent = 'Fix the deck diagnostics to preview this step.';
    return;
  }
  canvas.style.width = slide.width + 'px';
  canvas.style.height = slide.height + 'px';
  content.style.height = '100%';
  style.textContent = slide.css;
  canvas.style.transform = '';
  const before = new Map();
  if (slide.previous) {
    render(slide.previous, slide.assets);
    for (const node of content.querySelectorAll('[data-k]')) before.set(node.dataset.k, node.getBoundingClientRect());
  }
  render(slide.html, slide.assets);
  const frame = canvas.getBoundingClientRect();
  const moves = [];
  for (const node of content.querySelectorAll('[data-suada-line]')) {
    const row = Number(node.dataset.suadaLine) - 1;
    const rect = node.getBoundingClientRect();
    if (row === event.data.selected) node.style.outline = '3px solid #008bdd';
    if (rect.left < frame.left - 1 || rect.top < frame.top - 1 || rect.right > frame.right + 1 ||
        rect.bottom > frame.bottom + 1 || node.scrollWidth > node.clientWidth + 1) {
      const button = document.createElement('button');
      button.textContent = 'Overflow · line ' + (row + 1);
      button.onclick = () => host.postMessage({line: row, generation});
      status.append(button);
    }
  }
  if (slide.previous && content.firstElementChild?.dataset.transition === 'morph') {
    for (const node of content.querySelectorAll('[data-k]')) {
      if (node.parentElement.closest('[data-k]')) continue;
      const prev = before.get(node.dataset.from || node.dataset.k), rect = node.getBoundingClientRect();
      const start = prev ? {translate: (prev.x - rect.x) + 'px ' + (prev.y - rect.y) + 'px'} : {opacity: 0};
      const animation = node.animate([start, {}], {duration: 100});
      animation.pause();
      moves.push(animation);
    }
    seek.disabled = moves.length === 0;
    seek.oninput = () => moves.forEach(animation => { animation.currentTime = seek.valueAsNumber; });
    seek.oninput();
  }
  fit();
});
content.addEventListener('click', event => {
  if (!event.altKey) return;
  const element = event.target.closest('[data-suada-line]');
  if (element) host.postMessage({ line: Number(element.dataset.suadaLine) - 1, generation });
});
host.postMessage({ ready: true });
