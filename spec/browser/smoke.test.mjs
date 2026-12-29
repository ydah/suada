import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {once} from "node:events";
import {mkdtemp, readFile, rm} from "node:fs/promises";
import {createServer} from "node:http";
import {tmpdir} from "node:os";
import {extname, join} from "node:path";
import {after, before, test} from "node:test";
import {chromium, firefox, webkit} from "playwright";

const repository = new URL("../../", import.meta.url);
const engines = {chromium, firefox, webkit};
const names = process.argv[2] ? [process.argv[2]] : Object.keys(engines);
const types = {".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".json": "application/json"};
let output, server, origin;

before(async () => {
  output = await mkdtemp(join(tmpdir(), "suada-browser-"));
  const build = ["-rbundler/setup", "exe/suada", "build", "spec/fixtures/decks/motion/deck.md", "-o", output];
  execFileSync("ruby", build, {cwd: repository, stdio: "inherit"});
  if (process.platform === "win32") execFileSync("ruby", build, {cwd: repository, stdio: "inherit"});
  const manifest = JSON.parse(await readFile(join(output, "manifest.json"), "utf8"));
  const paths = ["index.html", "viewer.js", "motion.js", "suada.css", "manifest.json", ...manifest.slides.map(slide => slide.src)];
  const files = new Map(await Promise.all(paths.map(async path => ["/" + path, await readFile(join(output, path))])));
  server = createServer((request, response) => {
    const path = new URL(request.url, "http://127.0.0.1").pathname;
    if (!files.has(path)) return response.writeHead(404).end();
    response.writeHead(200, {"Content-Type": types[extname(path)] + "; charset=utf-8"}).end(files.get(path));
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  origin = `http://127.0.0.1:${server.address().port}/index.html`;
});

after(async () => {
  if (server?.listening) await new Promise((resolve, reject) => server.close(error => error ? reject(error) : resolve()));
  if (output) await rm(output, {recursive: true, force: true});
});

for (const name of names) {
  assert.ok(Object.hasOwn(engines, name), `Unknown browser engine: ${name}`);
  test(`${name} opens a deep link and supports reduced-motion keyboard navigation`, async t => {
    const browser = await engines[name].launch();
    t.after(() => browser.close());
    t.diagnostic(`${name} ${browser.version()} on ${process.platform}`);
    const page = await browser.newPage({reducedMotion: "reduce"});
    const errors = [];
    page.on("pageerror", error => errors.push(error.message));

    await page.goto(origin + "#list/2");
    const list = page.getByRole("heading", {name: "Order of operations"});
    const revealed = page.getByText("Multiply the factors.", {exact: true});
    await list.waitFor();
    await revealed.waitFor();
    assert.equal(await page.locator("#position").textContent(), "2 / 12 · Step 2 / 2");

    await page.keyboard.press("ArrowLeft");
    await page.waitForURL("**#list");
    await revealed.waitFor({state: "detached"});
    assert.equal(await list.evaluate(node => node.getRootNode().getAnimations().length), 0);

    await page.keyboard.press("Home");
    await page.waitForURL("**#heading");
    await page.getByRole("heading", {name: "A notebook of sums"}).waitFor();

    await page.evaluate(() => { window.print = () => { 
      window.printed = [...document.querySelectorAll("#print .suada-host")].filter(host => host.shadowRoot.querySelector(".suada-slide")).length;
    }; });
    await page.keyboard.press("ControlOrMeta+p");
    await page.waitForFunction(() => window.printed !== undefined);
    assert.equal(await page.evaluate(() => window.printed), 12);
    await page.evaluate(() => window.dispatchEvent(new Event("afterprint")));
    assert.equal(await page.locator("#print").count(), 0);

    const picture = "data:image/svg+xml," + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 30 20"/>');
    await page.setContent(`<link rel="stylesheet" href="${new URL("suada.css", origin)}"><section class="suada-slide"><table><tr><td><img style="width:240px" src="${picture}"></td></tr></table></section>`);
    assert.equal(await page.locator("img").evaluate(node => Math.round(node.getBoundingClientRect().height)), 160);
    assert.deepEqual(errors, []);
  });
}
