import {readJSON, viewport} from "./viewer.js";

const stage = document.querySelector("#stage");
const fallback = stage.firstElementChild;
const controls = document.querySelector(".controls");
const prev = document.querySelector("#prev");
const next = document.querySelector("#next");
const position = document.querySelector("output");

async function start() {
  const manifest = await readJSON("manifest.json");
  const count = manifest.slides[0].steps;
  const draw = viewport(stage, manifest);
  let step = 1;

  async function move(direction) {
    step = Math.max(1, Math.min(count, step + direction));
    const target = step;
    if (!await draw(0, target, direction)) return;
    position.textContent = `Step ${target} of ${count}`;
    for (const block of document.querySelectorAll(".source [data-step]")) {
      block.classList.toggle("active", Number(block.dataset.step) === target);
    }
    prev.disabled = target === 1;
    next.disabled = target === count;
  }

  await move(0);
  prev.addEventListener("click", () => move(-1).catch(showFallback));
  next.addEventListener("click", () => move(1).catch(showFallback));
  controls.hidden = false;
}

function showFallback() {
  stage.replaceChildren(fallback);
  controls.hidden = true;
}

start().catch(showFallback);
