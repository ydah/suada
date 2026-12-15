# frozen_string_literal: true

require "ferrum"
require "json"
require "timeout"
require "tmpdir"
require "webrick"
require_relative "../../lib/suada"
require_relative "../../lib/suada/stage_session"

Dir.mktmpdir("suada-navigation") do |dir|
  path = File.join(dir, "deck.md")
  text = 1_000.times.map do |index|
    %Q(<!-- {"key":"s#{index}"} -->\n# Page #{index}\n\nStep 1\n\n+++ {carry}\n\nStep 2\n\n+++ {carry}\n\nStep 3)
  end.join("\n\n---\n\n")
  File.write(path, text)
  deck = Suada.compile(path)
  abort "Unexpected deck" unless deck.slides.size == 1_000 && deck.slides.all? { |slide| slide.steps.size == 3 }

  out = File.join(dir, "dist")
  Suada::Emitter::Distribution.write(deck, out:, cover: false)
  http = WEBrick::HTTPServer.new(Port: 0, BindAddress: "127.0.0.1", DocumentRoot: out,
                                 AccessLog: [], Logger: WEBrick::Log.new(File::NULL))
  thread = Thread.new { http.start }
  browser = Ferrum::Browser.new(window_size: [1280, 720], timeout: 60)
  page = browser.create_page
  page.command("Emulation.setEmulatedMedia", features: [{name: "prefers-reduced-motion", value: "reduce"}])
  page.go_to("http://127.0.0.1:#{http.config.fetch(:Port)}")
  Timeout.timeout(15) { sleep 0.02 until page.evaluate("!!window.suadaTimeline") }
  info = page.evaluate(<<~JS)
    (() => {
      const frame = document.querySelector(".suada-host").shadowRoot.querySelector(".suada-frame");
      window.checkPosition = (key, step) => {
        const active = frame.lastElementChild;
        if (frame.children.length !== 1 || active.dataset.slideKey !== key || Number(active.dataset.step) !== step ||
            Suada.state().key !== key || Suada.state().step !== step || !active.textContent.includes("Step " + step)) {
          throw new Error("stale DOM at " + key + "/" + step);
        }
      };
      checkPosition("s0", 1);
      return {user_agent: navigator.userAgent, font: getComputedStyle(frame.querySelector("h1")).fontFamily,
              scale: devicePixelRatio, initial_ms: performance.now()};
    })()
  JS
  # Drop the first uncached request and race two others on reconnect.
  network = {latency: 0, downloadThroughput: -1, uploadThroughput: -1}
  page.command("Network.enable")
  page.command("Network.emulateNetworkConditions", **network, offline: true)
  page.evaluate(<<~JS)
    (async () => {
      let rejected = false;
      try { await Suada.navigate({key:"s400"}); } catch { rejected = true; }
      if (!rejected) throw new Error("expected an offline cache miss");
      checkPosition("s0", 1);
    })()
  JS
  page.command("Network.emulateNetworkConditions", **network, offline: false)
  page.evaluate(<<~JS)
    (async () => {
      await Promise.all([Suada.navigate({key:"s401"}), Suada.navigate({key:"s400"})]);
      checkPosition("s400", 1);
      await Suada.navigate("first");
      checkPosition("s0", 1);
    })()
  JS

  session = Suada::StageSession.new(deck)
  state = session.snapshot
  random = Random.new(42)
  position = 0
  samples = 10.times.map do |batch|
    targets = 1_000.times.map do |i|
      index = (batch * 1_000) + i
      action = index < 2_999 ? "next" : %w[prev jump next prev jump][index % 5]
      action = "jump" if (action == "next" && position == 2_999) || (action == "prev" && position.zero?)
      position = case action
                 when "next" then position + 1
                 when "prev" then position - 1
                 else random.rand(3_000)
                 end
      key = "s#{position / 3}"
      step = (position % 3) + 1
      command = state.slice("sessionId", "epoch", "version").merge("baseRevision" => state["revision"], "commandId" => index.to_s,
                                                                 "intent" => action, "key" => key, "step" => step)
      state = session.command(command)
      abort "Incorrect server position at #{index}" unless state["key"] == key && state["step"] == step

      [action, key, step]
    end
    times = page.evaluate(<<~JS, targets)
      async targets => {
        const times = [];
        for (const [action, key, step] of targets) {
          const start = performance.now();
          await Suada.navigate(action === "jump" ? {key,step} : action);
          times.push(performance.now() - start);
          checkPosition(key, step);
        }
        return times.sort((a,b) => a-b);
      }
    JS
    page.command("HeapProfiler.collectGarbage")
    counters = page.command("Memory.getDOMCounters")
    heap = page.command("Runtime.getHeapUsage")
    {operations: (batch + 1) * 1_000, median_ms: times[499], p95_ms: times[949], max_ms: times.last,
     nodes: counters.fetch("nodes"), heap_bytes: heap.fetch("usedSize")}
  end
  if samples.drop(2).each_cons(2).all? { |before, after| after[:nodes] > before[:nodes] }
    abort "DOM node count keeps increasing after all fragments were cached"
  end
  idle = 7.times.map do
    page.evaluate("true")
    page.command("HeapProfiler.collectGarbage")
    page.command("Runtime.getHeapUsage").fetch("usedSize")
  end
  puts JSON.pretty_generate(idle_heap_bytes: idle, ruby: RUBY_DESCRIPTION, input: Digest::SHA256.hexdigest(text), environment: info, samples:)
ensure
  browser&.quit
  http&.shutdown
  thread&.join
end
