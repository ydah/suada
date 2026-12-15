const chapters = document.querySelector(".chapters");
if (chapters) {
  const narrow = matchMedia("(max-width: 56rem)");
  chapters.open = !narrow.matches;
  narrow.addEventListener("change", () => { chapters.open = !narrow.matches; });
}

const root = new URL(".", document.currentScript.src);
const trigger = document.querySelector("#search");
const dialog = document.querySelector("dialog");
const input = dialog.querySelector("input");
const results = dialog.querySelector("#results");
let entries;

function search() {
  const query = input.value.trim().toLowerCase();
  results.replaceChildren();
  if (!query || !entries) return;
  const words = query.split(/\s+/);
  const matches = entries.filter(entry => words.every(word => entry.content.includes(word)));
  function rank(entry) {
    if (entry.title.toLowerCase() === query) return 3;
    if (entry.title.toLowerCase().includes(query)) return 2;
    return entry.text.trimStart().toLowerCase().startsWith(query) ? 1 : 0;
  }
  matches.sort((a, b) => rank(b) - rank(a));
  if (!matches.length) results.textContent = "No results. Try a command, option or diagnostic code.";
  for (const entry of matches.slice(0, 15)) {
    const link = document.createElement("a");
    link.href = new URL(entry.url, root);
    link.textContent = entry.title;
    const page = document.createElement("small");
    page.textContent = entry.page;
    link.append(page);
    link.addEventListener("click", () => dialog.close());
    results.append(link);
  }
}

async function openSearch() {
  dialog.showModal();
  input.select();
  if (entries) return;
  results.textContent = "Loading…";
  try {
    const response = await fetch(new URL("search.json", root));
    if (!response.ok) throw new Error();
    entries = await response.json();
    for (const entry of entries) entry.content = [entry.page, entry.title, entry.text].join(" ").toLowerCase();
    search();
  } catch {
    results.textContent = "Search is unavailable. Check your connection and reopen search.";
  }
}

trigger.hidden = false;
trigger.addEventListener("click", openSearch);
input.addEventListener("input", search);
document.addEventListener("keydown", event => {
  if (!dialog.open && (event.key === "/" || ((event.metaKey || event.ctrlKey) && event.key === "k"))) {
    event.preventDefault();
    openSearch();
  }
});
dialog.addEventListener("keydown", event => {
  if (event.key === "Enter" && event.target === input) {
    event.preventDefault();
    results.firstElementChild?.click();
  }
  if (event.key === "ArrowDown" || event.key === "ArrowUp") {
    event.preventDefault();
    const links = [input, ...results.children];
    const next = links.indexOf(event.target) + (event.key === "ArrowDown" ? 1 : -1);
    links.at(next % links.length).focus();
  }
});
