# frozen_string_literal: true

require "digest"
require "ferrum"
require "json"
require "timeout"
require "tmpdir"

# Match the 300-slide mix in compile.rb. Only the middle code slide quotes a file.
def deck_text
  300.times.map do |i|
    case i % 3
    when 0
      "# List #{i}\n\n- alpha #{i}\n- beta\n\n+++ {carry}\n\n- alpha #{i}\n- beta\n- gamma\n\n+++ {carry}\n\nA [result]{k=r#{i}} paragraph."
    when 1
      code = i == 151 ? " src=example.rb range=2-3}\n" : "}\nx = 1 + 2\nputs x * #{i}\n"
      "# Code #{i}\n\n```ruby {glyphs k=c#{i} mark-a='1 + 2'#{code}```\n\n+++ {carry}\n\n```ruby {glyphs k=c#{i}}\nx = 3\nputs x * #{i}\n```"
    else
      "# Text #{i}\n\nParagraph #{i}.\n\n> Quotation #{i}"
    end
  end.join("\n\n---\n\n") + "\n"
end

def excerpt(index)
  name = index.even? ? "x#{index}" : "number#{index}"
  "#{name} = 1 + 2\nputs #{name} * 151"
end

def wait_for_update(page, previous, expected)
  page.evaluate(<<~'JS', previous, expected)
    async (previous, expected) => {
      const deadline = performance.now() + 8000;
      let prior, status;
      while (performance.now() < deadline) {
        await new Promise(requestAnimationFrame);
        const error = document.querySelector("#error:not([hidden])");
        if (error?.textContent) throw new Error(error.textContent);
        const generation = Number(document.documentElement.dataset.generation);
        const root = document.querySelector("#stage .suada-host")?.shadowRoot;
        const slides = root?.querySelectorAll(".suada-slide");
        const slide = slides?.[0];
        const code = slide?.querySelector("pre[data-k=c151]");
        const mark = slide?.querySelector(".suada-mark");
        const glyphs = [...(code?.querySelectorAll("[data-mark=a]") || [])];
        status = {generation, key: slide?.dataset.slideKey, text: code?.textContent,
                  marks: glyphs.map(node => node.textContent).join("")};
        if (!(generation > previous) || slides?.length !== 1 || status.key !== "code-151" ||
            slide.dataset.step !== "1" || status.text?.trimEnd() !== expected || status.marks !== "1 + 2" ||
            !mark || document.fonts.status !== "loaded" || root.getAnimations().length) {
          prior = null;
          continue;
        }
        const box = mark.getBoundingClientRect();
        const covered = glyphs.every(node => {
          const rect = node.getBoundingClientRect();
          const x = rect.left + rect.width / 2, y = rect.top + rect.height / 2;
          return x >= box.left && x <= box.right && y >= box.top && y <= box.bottom;
        });
        const current = JSON.stringify([generation, box.x, box.y, box.width, box.height]);
        if (covered && current === prior) return generation;
        prior = covered ? current : null;
      }
      throw new Error("stale preview or decoration: " + JSON.stringify(status));
    }
  JS
end

runs = Integer(ENV.fetch("SUADA_BENCH_RUNS", "100"))
abort "expected a positive run count" unless runs.positive?
Dir.mktmpdir("suada-preview") do |dir|
  path = File.join(dir, "deck.md")
  source = File.join(dir, "example.rb")
  temp = File.join(dir, "example.tmp")
  File.write(path, deck_text)
  File.write(source, "# before\n#{excerpt(0)}\n# after\n")
  reader, writer = IO.pipe
  child = Process.spawn(RbConfig.ruby, File.expand_path("../../exe/suada", __dir__), "preview", path, "--no-open", out: writer)
  writer.close
  url = Timeout.timeout(15) { reader.gets }.to_s.strip
  abort "preview did not start" unless url.start_with?("http://127.0.0.1:")
  browser = Ferrum::Browser.new(window_size: [1280, 800], timeout: 12)
  page = browser.create_page
  page.go_to("#{url}#code-151/1")
  generation = wait_for_update(page, 0, excerpt(0))
  info = page.evaluate(<<~JS)
    (() => {
      const code = document.querySelector("#stage .suada-host").shadowRoot.querySelector("pre code");
      return {user_agent: navigator.userAgent, font: getComputedStyle(code).fontFamily,
              scale: devicePixelRatio, slides: document.querySelectorAll("#overview li").length};
    })()
  JS
  abort "expected 300 slides" unless info.fetch("slides") == 300
  samples = (1..runs).map do |i|
    expected = excerpt(i)
    File.write(temp, "# before\n#{expected}\n# after\n")
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    File.rename(temp, source)
    generation = wait_for_update(page, generation, expected)
    (Process.clock_gettime(Process::CLOCK_MONOTONIC) - start) * 1000
  end.sort
  p95 = samples.fetch((runs * 0.95).ceil - 1)
  puts JSON.pretty_generate(info.merge(ruby: RUBY_DESCRIPTION, deck_sha256: Digest::SHA256.file(path).hexdigest,
                                       runs:, min_ms: samples.first, median_ms: (samples[(runs - 1) / 2] + samples[runs / 2]) / 2,
                                       p95_ms: p95, max_ms: samples.last, target_ms: 300, over_target: samples.count { |ms| ms > 300 }))
  abort "preview p95 exceeded 300 ms" if p95 > 300
ensure
  browser&.quit
  reader&.close
  writer&.close unless writer&.closed?
  # The preview holds an open long poll. Its cache belongs to the temporary directory.
  if child && !Process.waitpid(child, Process::WNOHANG)
    Process.kill("KILL", child)
    Process.wait(child)
  end
end
