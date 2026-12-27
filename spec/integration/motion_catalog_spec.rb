# frozen_string_literal: true

require_relative "../support/chrome"
require "suada"
require "timeout"
require "tmpdir"
require "webrick"

RSpec.describe "the compiled motion catalog in Chrome" do
  around do |example|
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    Dir.mktmpdir do |dir|
      fixture = example.metadata[:motion_v2] ? "motion-v2" : "motion"
      Suada.build(File.expand_path("../fixtures/decks/#{fixture}/deck.md", __dir__), out: dir)
      server = WEBrick::HTTPServer.new(Port: 0, BindAddress: "127.0.0.1", DocumentRoot: dir,
                                      Logger: WEBrick::Log.new(File::NULL), AccessLog: [])
      thread = Thread.new { server.start }
      begin
        @url = "http://127.0.0.1:#{server.config.fetch(:Port)}/"
        browser = Chrome.start(window_size: [960, 640])
        @page = browser.create_page
        example.run
      ensure
        browser&.quit
        server.shutdown
        thread.join
      end
    end
  end

  def wait_until(&condition)
    Timeout.timeout(8) { sleep 0.02 until condition.call }
  end

  def open_at(key)
    @page.go_to(@url + "#" + key)
    wait_until { @page.evaluate("!!window.suadaTimeline && Suada.state().key === #{key.to_json} && Suada.state().step === 1") }
    @page.evaluate(<<~JS)
      window.stage = document.querySelector('#stage .suada-host').shadowRoot;
      window.section = () => stage.querySelector('.suada-frame').lastElementChild;
      window.rect = selector => section().querySelector(selector).getBoundingClientRect().toJSON();
    JS
  end

  def shown(hash)
    wait_until do
      @page.evaluate("location.hash") == "#" + hash &&
        @page.evaluate("stage.getAnimations().length === 0 && stage.querySelectorAll('section').length === 1")
    end
    expect(@page.at_css("#error").text).to be_empty
  end

  def advance(hash)
    @page.keyboard.type(:right)
    shown(hash)
  end

  def expression(key)
    @page.evaluate(%(section().querySelector('[data-k="#{key}"] code').textContent.trim()))
  end

  def box(selector)
    @page.evaluate("rect(#{selector.to_json})")
  end

  it "plays the twelve scenes with the expected layout, glyphs, timing and decorations" do
    open_at("heading")
    shown("heading")
    first_heading = box("h1")
    advance("heading/2")
    expect(box("h1").fetch("top")).to be < first_heading.fetch("top")
    advance("list")
    advance("list/2")
    expect(@page.evaluate("Array.from(section().querySelectorAll('li'), el => el.textContent)"))
      .to eq(["Read the expression.", "Multiply the factors.", "Write the answer."])

    advance("simplify")
    original = @page.evaluate("Array.from(section().querySelectorAll('.suada-g'), el => el.dataset.k)")
    advance("simplify/2")
    expect(expression("line")).to eq("6 + 4")
    remaining = @page.evaluate("Array.from(section().querySelectorAll('.suada-g'), el => el.dataset.k)")
    expect(remaining - original).to be_empty
    advance("derive")
    advance("derive/2")
    expect(expression("partial")).to eq("2 + 12")
    expect(@page.evaluate("section().querySelectorAll('[data-k=partial] .suada-g[data-from]').length")).to be_positive
    advance("promote")
    output_top = box("[data-k=partial]").fetch("top")
    advance("promote/2")
    expect(box("[data-k=partial]").fetch("top")).to be < output_top
    expect(expression("sum")).to eq("14")
    advance("plate")
    original_width = box(".suada-plate").fetch("width")
    advance("plate/2")
    expect(box(".suada-plate").fetch("width")).to be > original_width
    advance("marker")
    advance("marker/2")
    expect(@page.evaluate("section().querySelectorAll('.suada-mark').length")).to eq(1)
    expect(@page.evaluate("Array.from(section().querySelectorAll('.suada-g[data-mark]'), el => el.textContent).join('')")).to eq("11 + 5")
    mark = box(".suada-mark")
    expect(mark.fetch("left")).to be < box(".suada-g[data-mark]").fetch("right")
    expect(mark.fetch("right")).to be >= box(".suada-g[data-mark]:last-child").fetch("left")
    advance("callout")
    advance("callout/2")
    target, callout = box("[data-k=target]"), box(".suada-call")
    expect(callout.fetch("top")).to be > target.fetch("bottom")
    expect(callout.fetch("left") + (callout.fetch("width") / 2)).to be_within(2).of(target.fetch("left") + (target.fetch("width") / 2))
    advance("replace")
    advance("replace/2")
    expect(@page.evaluate("section().querySelector('del').textContent")).to eq("predict")
    advance("auto")
    shown("auto/2")
    advance("auto/3")
    expect(@page.evaluate("section().querySelector('p').textContent")).to eq("Thirty.")
    advance("persistent")
    left = box("[data-k=brand]").fetch("left")
    advance("reduced")
    expect(box("[data-k=brand]").fetch("left")).to be > left
  end

  it "keeps the final marker and callout visible without playing reduced-motion animations" do
    @page.command("Emulation.setEmulatedMedia", features: [{name: "prefers-reduced-motion", value: "reduce"}])
    open_at("persistent")
    shown("persistent")
    @page.keyboard.type(:right)
    wait_until { @page.evaluate("location.hash === '#reduced' && !!section().querySelector('.suada-mark')") }
    expect(@page.evaluate("stage.getAnimations().length")).to eq(0)
    expect(@page.evaluate("stage.querySelectorAll('section').length")).to eq(1)
    expect(box(".suada-mark").fetch("width")).to be_positive
    expect(box(".suada-call").fetch("top")).to be > box("[data-k=value]").fetch("bottom")
  end

  it "plays the eight text, math and code scenes through the composed deck", :motion_v2 do
    open_at("text-morph")
    keyed = "Array.from(section().querySelectorAll('[data-k=equation] .suada-g'), el => el.dataset.k)"
    before = @page.evaluate(keyed)
    advance("text-morph/2")
    expect(@page.evaluate(keyed)[0...-1]).to eq(before[0...-1])
    expect(@page.evaluate("section().querySelector('h1').textContent")).to eq("a + c")

    open_at("staggered-entry")
    @page.evaluate("suadaTimeline.show(Suada.state().index, 2, 1)")
    delays = @page.evaluate(<<~JS)
      ['first', 'second'].map(key => section().querySelector(`[data-k=${key}]`).getAnimations()[0].effect.getTiming().delay)
    JS
    expect(delays.last).to be > delays.first

    open_at("sink-exit")
    @page.evaluate("suadaTimeline.show(Suada.state().index, 2, 1)")
    transform = @page.evaluate("stage.querySelector('[data-k=term]').getAnimations()[0].effect.getKeyframes().at(-1).transform")
    expect(transform).to match(/translateY\(0?\.6em\)/)

    open_at("instant-exit")
    @page.evaluate("suadaTimeline.show(Suada.state().index, 2, 1)")
    expect(@page.evaluate("getComputedStyle(stage.querySelector('[data-k=label]')).visibility")).to eq("hidden")

    open_at("binomial")
    terms = @page.evaluate("Array.from(section().querySelectorAll('mi[data-k]'), el => el.dataset.k)")
    advance("binomial/2")
    final = @page.evaluate("Array.from(section().querySelectorAll('mi[data-k]'), el => el.dataset.k)")
    expect(final & terms).to eq(terms)
    expect(final.count).to eq(4)

    open_at("focus-lines")
    expect(@page.evaluate("section().querySelector('[data-dim]').dataset.lineNumber")).to eq("2")
    advance("focus-lines/2")
    expect(@page.evaluate("section().querySelector('[data-dim]').dataset.lineNumber")).to eq("1")
    expect(@page.evaluate("section().querySelectorAll('[data-line-number]').length")).to eq(2)

    advance("diff-lines")
    advance("diff-lines/2")
    expect(@page.evaluate("Array.from(section().querySelectorAll('[data-diff]'), el => el.dataset.diff)")).to eq(%w[delete add])

    advance("combined-glyph")
    advance("combined-glyph/2")
    expect(@page.evaluate("Array.from(section().querySelectorAll('.suada-g'), el => el.textContent)")).to eq(["👩‍💻", " ", "🇯🇵"])
    expect(@page.evaluate("section().querySelectorAll('.suada-mark').length")).to eq(1)
  end

  it "exposes the slide and its controls in the accessibility tree and keeps them keyboard reachable" do
    open_at("heading")
    tree = @page.command("Accessibility.getFullAXTree").fetch("nodes")
    names = tree.map { |node| [node.dig("role", "value"), node.dig("name", "value")] }
    expect(names).to include(["heading", "A notebook of sums"], ["navigation", "Slide navigation"],
                             ["link", "Text outline"], ["button", "Next slide"])
    @page.keyboard.type(:tab)
    expect(@page.evaluate("document.activeElement.textContent")).to eq("Text outline")
    advance("heading/2")
    expect(@page.evaluate("document.activeElement.textContent")).to eq("Text outline")
    expect(@page.at_css("#position").attribute("aria-live")).to eq("polite")
  end
end
