const reader = document.querySelector("#reader");
const query = reader.querySelector("input");
const normalize = value => value.normalize("NFKC").toLowerCase();
const entries = Array.from(reader.querySelectorAll("article"), article => ({
  article, text: normalize(article.closest("section").querySelector("h2").textContent + "\n" + article.textContent)
}));
query.addEventListener("input", () => {
  const term = normalize(query.value.trim());
  for (const {article, text} of entries) article.hidden = !text.includes(term);
  for (const section of reader.querySelectorAll("section")) {
    section.hidden = !section.querySelector("article:not([hidden])");
  }
  reader.querySelector("output").textContent = entries.filter(item => !item.article.hidden).length + (/^ja\b/i.test(document.documentElement.lang) ? " ステップ" : " steps");
});
reader.addEventListener("click", event => {
  const link = event.target.closest("a[href]");
  if (!link) return;
  if (link.matches("[data-footnote-ref], [data-footnote-backref]")) {
    event.preventDefault();
    reader.querySelector("#" + CSS.escape(link.hash.slice(1)))?.focus();
  } else if (reader.matches(":popover-open") && link.hash) {
    reader.hidePopover();
  }
});
