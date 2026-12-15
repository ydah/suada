# frozen_string_literal: true

require "ferrum"
require "fileutils"
require "tmpdir"
require "timeout"

TRIALS = 20
EXE = File.expand_path("../../exe/suada", __dir__)
SAMPLE = File.expand_path("../../lib/suada/examples", __dir__)

def monotonic_ms = Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond)

def with_server(path, id, final:)
  reader, writer = IO.pipe
  options = id ? ["--resume", id] : ["--recoverable"]
  log = File.expand_path("../server.log", File.dirname(path))
  start = monotonic_ms
  pid = Process.spawn(RbConfig.ruby, EXE, "present", path, "--edition", "stage", "--no-open", *options, out: writer, err: log)
  writer.close
  url = Timeout.timeout(15) { reader.gets }.to_s.strip
  raise "server failed to start" unless url.start_with?("http://127.0.0.1:")

  yield url, start
  Process.kill("KILL", pid) unless final
  _, status = Timeout.timeout(5) { Process.wait2(pid) }
  pid = nil
  raise "unexpected server exit: #{status}" unless final ? status.success? : status.termsig == Signal.list.fetch("KILL")
ensure
  reader&.close
  writer&.close
  if pid && !Process.waitpid(pid, Process::WNOHANG)
    Process.kill("KILL", pid)
    Process.wait(pid)
  end
  warn File.read(log) if $! && log && File.file?(log)
end

def wait_until(page, condition)
  Timeout.timeout(12) { sleep 0.02 until page.evaluate(condition) }
rescue Timeout::Error
  raise "timeout waiting for #{condition}: #{page.evaluate("document.body.innerText").to_s.slice(0, 300)}"
end

def checkpoint(page, index)
  key, step = index.even? ? ["parse", 4] : ["walk", 2]
  state = page.evaluate(<<~JS)
    (async () => {
      let state = await (await fetch("stage")).json();
      for (const intent of ["start", "jump"]) {
        const {version, sessionId, epoch, revision} = state;
        const body = JSON.stringify({version, sessionId, epoch, baseRevision: revision,
          commandId: crypto.randomUUID(), intent, key: "#{key}", step: #{step}});
        state = await (await fetch("stage", {method: "POST", body, headers: {"Content-Type": "application/json"}})).json();
      }
      return state;
    })()
  JS
  raise "checkpoint not confirmed" unless state.values_at("key", "step", "running", "warning") == [key, step, true, nil]

  state
end

def monitor(expected)
  <<~JS
    window.probe = {approved: false, covered: 0, exposed: 0, faults: []};
    function sample() {
      const stage = document.querySelector("#stage");
      if (!stage) return;
      const slides = stage.querySelector(".suada-host")?.shadowRoot?.querySelectorAll(".suada-slide") || [];
      for (const slide of slides) {
        const position = slide.dataset.slideKey + "/" + slide.dataset.step;
        if (position !== "#{expected}") probe.faults.push(position);
      }
      if (!stage.classList.contains("blackout")) {
        if (!probe.approved || slides.length !== 1) probe.faults.push("premature projection");
        probe.exposed++;
      } else if (slides.length === 1) probe.covered++;
    }
    new MutationObserver(sample).observe(document, {subtree:true, childList:true, attributes:true});
    function frame() { sample(); requestAnimationFrame(frame); }
    requestAnimationFrame(frame);
  JS
end

def black?(page)
  image = page.screenshot(encoding: :base64)
  page.evaluate(<<~JS)
    (async () => {
      const image = new Image();
      image.src = "data:image/png;base64,#{image}";
      await image.decode();
      const canvas = document.createElement("canvas");
      canvas.width = image.width;
      canvas.height = image.height;
      const ctx = canvas.getContext("2d");
      ctx.drawImage(image, 0, 0);
      return ctx.getImageData(0, 0, image.width, image.height).data.every((v,i) => i % 4 === 3 ? v === 255 : v === 0);
    })()
  JS
end

def verify_recovery(browser, page, url, start, saved)
  expected = saved.values_at("key", "step").join("/")
  audience = browser.create_page
  audience.command("Page.addScriptToEvaluateOnNewDocument", source: monitor(expected))
  audience.go_to(URI.join(url, "present.html#intro").to_s)
  page.go_to(url)
  wait_until(page, <<~JS)
    document.querySelector("#project:not([hidden])")?.getClientRects().length &&
    document.querySelector("#stage .suada-host")?.shadowRoot?.querySelector(
      '.suada-slide[data-slide-key="#{saved.fetch("key")}"][data-step="#{saved.fetch("step")}"]') != null
  JS
  wait_until(audience, "probe.covered > 0 && document.fonts.status === 'loaded'")
  elapsed = monotonic_ms - start
  restored = page.evaluate("fetch('stage').then(r => r.json())")
  fields = %w[sessionId key step route elapsedMs]
  raise "incorrect position or clock" unless restored.slice(*fields) == saved.slice(*fields)
  raise "unsafe restart" unless restored.values_at("running", "blackout", "restored") == [false, true, true]
  raise "curtain not black" unless black?(audience)

  audience.evaluate("probe.approved = true")
  page.evaluate("document.querySelector('#project').click()")
  wait_until(audience, "probe.exposed > 0")
  raise "still black after approval" if black?(audience)
  faults = audience.evaluate("probe.faults")
  raise "wrong frames for #{expected}: #{faults}" unless faults.empty?

  elapsed
ensure
  audience&.close
end

Dir.mktmpdir("suada-recovery-") do |root|
  FileUtils.cp_r(SAMPLE, File.join(root, "talk"))
  path = File.join(root, "talk", "deck.md")
  browser = Ferrum::Browser.new(window_size: [1280, 720], timeout: 15)
  puts "#{RUBY_DESCRIPTION}, #{browser.command("Browser.getVersion").fetch("product")}"
  saved = nil
  times = []
  (0..TRIALS).each do |index|
    with_server(path, saved&.fetch("sessionId"), final: index == TRIALS) do |url, start|
      page = browser.create_page
      if saved
        times << verify_recovery(browser, page, url, start, saved)
        puts "#{index} #{saved.values_at("key", "step").join("/")} #{times.last} ms"
      else
        page.go_to(url)
        wait_until(page, "!!document.querySelector('#stage-bar')")
      end
      if index == TRIALS
        page.evaluate("fetch('/__suada/close', {method:'POST'}).then(r => r.ok)")
      else
        saved = checkpoint(page, index)
      end
    ensure
      page&.close
    end
  end
  ordered = times.sort
  puts "20 recoveries, 0 wrong frames, median #{(ordered[9] + ordered[10]) / 2.0} ms, p95 #{ordered[18]} ms, max #{ordered.last} ms"
  abort "10 second recovery budget exceeded" if ordered.last > 10_000
ensure
  browser&.quit
end
