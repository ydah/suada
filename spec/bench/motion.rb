# frozen_string_literal: true

require "ferrum"
require "fileutils"
require "json"
require "timeout"
require "tmpdir"
require "webrick"
require_relative "../../lib/suada"

Dir.mktmpdir("suada-motion-bench") do |dir|
  deck = File.join(dir, "deck.md")
  line = "x" * 50
  code = "#{line}\n" * 10
  step = "# Move 500 glyphs\n\n```text {glyphs k=sample}\n#{code}```\n"
  File.write(deck, "#{step}\n+++\n\n#{step}")
  FileUtils.mkdir_p(File.join(dir, "css"))
  File.write(File.join(dir, "css/bench.css"), <<~CSS)
    .suada-slide { --suada-morph-duration: 1500ms; }
    [data-step="2"] .slot-code { margin-left: 160px; }
  CSS
  dist = File.join(dir, "dist")
  Suada.build(deck, out: dist)
  server = WEBrick::HTTPServer.new(Port: 0, BindAddress: "127.0.0.1", DocumentRoot: dist,
                                  Logger: WEBrick::Log.new(File::NULL), AccessLog: [])
  thread = Thread.new { server.start }
  browser = Ferrum::Browser.new(window_size: [1280, 800], timeout: 15)
  page = browser.create_page
  page.go_to("http://127.0.0.1:#{server.config.fetch(:Port)}")
  Timeout.timeout(10) { sleep 0.01 until page.evaluate("typeof window.suadaTimeline === 'object'") }
  result = page.evaluate(<<~JS)
    (async () => {
      const root = document.querySelector('.suada-host').shadowRoot;
      const step = () => root.querySelector('.suada-frame').lastElementChild;
      const raf = () => new Promise(resolve => requestAnimationFrame(resolve));
      for (let i = 0; i < 10; i++) await raf();
      const start = performance.now();
      await Suada.navigate('next');
      while (root.getAnimations().length === 0 && performance.now() < start + 500) await raf();
      const setup = performance.now() - start;
      const glyphs = [...step().querySelectorAll('.suada-g')].filter(node => node.textContent === 'x');
      const moving = glyphs.filter(node => node.getAnimations().some(animation => animation.playState === 'running')).length;
      if (Suada.state().step !== 2 || glyphs.length !== 500 || moving !== 500) throw new Error(`Expected 500 moving glyphs, got ${moving}`);
      const frames = [];
      let previous = await raf();
      while (root.getAnimations().length > 0) {
        const now = await raf();
        frames.push(now - previous);
        previous = now;
      }
      if (frames.length < 2) throw new Error('Transition ended before frame sampling');
      const average = frames.reduce((sum, duration) => sum + duration, 0) / frames.length;
      const ordered = frames.toSorted((a, b) => a - b);
      return { glyphs: glyphs.length, setup_ms: setup, frames: frames.length, fps: 1000 / average,
               p95_frame_ms: ordered[Math.ceil(frames.length * 0.95) - 1], max_frame_ms: ordered.at(-1) };
    })()
  JS
  puts JSON.pretty_generate(result)
ensure
  browser&.quit
  server&.shutdown
  thread&.join
end
