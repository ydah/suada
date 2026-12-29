# frozen_string_literal: true

require "tmpdir"
require "suada/preflight"

RSpec.describe Suada::Preflight do
  it "builds the seven Japanese technical layouts without changing standard dispatch" do
    path = File.expand_path("../../lib/suada/examples/typography/deck.md", __dir__)
    deck = Suada.compile(path)
    expect(deck.slides.map(&:layout)).to eq(%w[opening quotation diagram contrast code table ending])
    expect(deck.slides[1].html).to include("<ruby>", "<rt>")
  end

  it "counts only the part of a subtitle band inside a letterboxed slide" do
    result = described_class.projection(1600, 900, "1024x768", 120)
    expect(result).to include(scale: 0.64, offsetX: 0, offsetY: 96, reservedBottom: 37.5)
    expect(described_class.projection(1600, 900, "1024x768", 50)[:reservedBottom]).to eq(0)
    expect { described_class.projection(1600, 900, "1024x768", -1) }.to raise_error(Suada::UsageError)
  end

  it "rejects malformed display dimensions and refuses to overwrite an input" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, "# Test")
      deck = Suada.compile(path)
      expect { described_class.run(deck, path, screen: "0x100") }.to raise_error(Suada::UsageError)
      expect { described_class.run(deck, path, visual: path) }.to raise_error(Suada::UsageError)
      expect(File.read(path)).to eq("# Test")
    end
  end

  context "with Chrome" do
    around do |example|
      skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

      Dir.mktmpdir do |dir|
        @path = File.join(dir, "deck.md")
        @output = File.join(dir, "check.json")
        @css = File.join(dir, "css", "custom.css")
        Dir.mkdir(File.dirname(@css))
        File.write(@css, "")
        example.run
      end
    end

    it "retains individual issues, source lines, unknown contrast and actual projected sizes" do
      File.write(@path, "<!-- {\"key\":\"show\"} -->\n# Show\n\n<ruby>One<rt>1</rt></ruby>\n\nTwo\n")
      File.write(@css, <<~CSS)
        .suada-slide { background: linear-gradient(white, black); }
        .suada-slide p { font-size: 32px; position: relative; left: 1600px; }
      CSS
      deck = Suada::Pipeline::Session.new(@path, preview: true).compile
      described_class.run(deck, @path, screen: "1024x768", visual: @output)
      report = JSON.parse(File.read(@output))
      expect(report["version"]).to eq("suada.visual/1")
      rows = report.fetch("measurements")
      expect(rows).to include(a_hash_including("rule" => "motion-workload", "glyphs" => 0, "keyedElements" => a_kind_of(Integer)))
      expect(rows.select { |row| row["rule"] == "overflow" && row["status"] == "fail" }.map { |row| row["line"] }).to include(4, 6)
      expect(rows).to include(a_hash_including("rule" => "contrast", "status" => "unknown", "key" => "show"))
      expect(rows).to include(a_hash_including("rule" => "min-font-size", "projectedFontPx" => 32 * report.dig("projection", "scale")))
      expect(rows.select { |row| row["rule"] == "min-font-size" && row["line"] == 4 }.map { |row| row["fontPx"] }.uniq).to eq([32])
    end

    it "walks every step of both distributions, distinguishes links from resources and excludes notes" do
      File.write(@path, "<!-- {\"key\":\"show\"} -->\n# 初め\n\n[More](https://example.org)\n\n<!-- talk-secret -->\n\n+++ {carry}\n\n終わり\n")
      findings = described_class.run(Suada.compile(@path), @path, offline: true, visual: @output)
      expect(findings.map(&:code)).not_to include("SU0813")
      report = JSON.parse(File.read(@output))
      expect(report["offline"].map { |row| row.values_at("format", "step", "status") }).to eq(
        [["http", 1, "pass"], ["http", 2, "pass"], ["file", 1, "pass"], ["file", 2, "pass"]]
      )
      expect(report["offline"].first["links"]).to include("https://example.org/")
      expect(File.read(@output)).not_to include("talk-secret")
    end

    it "reports undecodable images at the affected key and step" do
      File.write(@path, "<!-- {\"key\":\"demo\"} -->\n# Intro\n\n+++ {carry}\n\n![Description](bad.png)\n")
      File.write(File.join(File.dirname(@path), "bad.png"), "invalid image")
      findings = described_class.run(Suada.compile(@path), @path, offline: true, visual: @output)
      expect(findings).to include(an_object_having_attributes(code: "SU0813", severity: "error", slide_key: "demo", step_number: 2))
      expect(JSON.parse(File.read(@output)).fetch("offline").map { |row| row["status"] }).to eq(%w[pass fail pass fail])
    end

    it "reports unavailable local fonts and content lost under print or reduced motion" do
      File.write(@path, "# First\n\nText\n")
      File.write(@css, <<~CSS)
        @media print { p { display:none; } }
        @media (prefers-reduced-motion: reduce) { h1 { visibility:hidden; } }
      CSS
      described_class.run(Suada.compile(@path), @path, visual: @output)
      losses = JSON.parse(File.read(@output)).fetch("measurements").select { |row| row["rule"] == "content-loss" }
      expect(losses.map { |row| row["mode"] }).to contain_exactly("print", "reduced")

      Dir.mkdir(File.join(File.dirname(@path), "fonts"))
      File.write(File.join(File.dirname(@path), "fonts", "broken.woff2"), "bad")
      File.write(@css, "@font-face { font-family: Demo; src: url(../fonts/broken.woff2) } p { font-family: Demo }")
      findings = described_class.run(Suada.compile(@path), @path, offline: true, visual: @output)
      expect(findings).to include(an_object_having_attributes(code: "SU0813", message: /font/))
      expect(JSON.parse(File.read(@output)).fetch("offline").map { |row| row["status"] }).to eq(%w[fail fail])
    end

    it "compares pixels and content across a Japanese glyph and MathML transition" do
      File.write(@path, <<~DECK)
        # 変化
        $x_i$

        ```ruby {glyphs}
        a = '🧑‍💻'
        ```

        +++
        # 変化
        $x_i+1$

        ```ruby {glyphs}
        b = '🧑‍💻'
        ```
      DECK
      deck = Suada.compile(@path)
      Suada::BrowserOutput.with_distribution(deck, 1280, 720) do |page, http, _single|
        page.go_to(http)
        page.evaluate("new Promise(resolve => { const ready = () => window.suadaTimeline ? resolve(true) : requestAnimationFrame(ready); ready(); })")
        duration = page.evaluate("suadaTimeline.show(0, 2, 1)")
        expect(duration).to be_positive
        capture = lambda do
          page.evaluate("new Promise(done => requestAnimationFrame(() => requestAnimationFrame(() => done(true))))")
          page.command("Page.captureScreenshot", format: "png").fetch("data")
        end
        shots = [0, duration / 2, duration].map do |ms|
          page.evaluate("suadaTimeline.seek(#{ms})")
          capture.call
        end
        shots.combination(2) { |pair| expect(Suada::BrowserOutput.pixel_difference(page, pair)).to be_positive }
        page.evaluate("suadaTimeline.show(0, 2, 0)")
        # Composited glyph edges can differ from a direct cut on Linux.
        difference = Suada::BrowserOutput.pixel_difference(page, [shots.last, capture.call])
        expect(difference).to be < 1280 * 720 * 0.001
        state = page.evaluate(<<~JS)
          (() => {
            const slide = document.querySelector(".suada-host").shadowRoot.querySelector("section");
            return [slide.querySelector("h1").textContent, slide.querySelector("math").textContent,
                    ...Array.from(slide.querySelectorAll(".suada-g"), node => node.textContent)];
          })()
        JS
        expect(state).to include("変化", "🧑‍💻", "b")
        expect(state[1]).to include("1")
      end
    end
  end
end
