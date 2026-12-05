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

function fit() {
  canvas.style.transform = `scale(${Math.min(innerWidth / canvas.offsetWidth, innerHeight / canvas.offsetHeight)})`;
}
window.addEventListener('resize', fit);
window.addEventListener('message', event => {
  const slide = event.data.slide;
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
  const template = document.createElement('template');
  template.innerHTML = slide.html;
  for (const child of template.content.childNodes) content.appendChild(safeNode(child, slide.assets));
  fit();
});
content.addEventListener('click', event => {
  if (!event.altKey) return;
  const element = event.target.closest('[data-suada-line]');
  if (element) host.postMessage({ line: Number(element.dataset.suadaLine) - 1 });
});
host.postMessage({ ready: true });
