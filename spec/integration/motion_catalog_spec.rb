# frozen_string_literal: true

require "ferrum"
require "suada"
require "timeout"
require "tmpdir"
require "webrick"

RSpec.describe "the compiled motion catalog in Chrome" do
  around do |example|
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    Dir.mktmpdir do |dir|
      Suada.build(File.expand_path("../fixtures/decks/motion/deck.md", __dir__), out: dir)
      server = WEBrick::HTTPServer.new(Port: 0, BindAddress: "127.0.0.1", DocumentRoot: dir,
                                      Logger: WEBrick::Log.new(File::NULL), AccessLog: [])
      thread = Thread.new { server.start }
      begin
        @url = "http://127.0.0.1:#{server.config.fetch(:Port)}/"
        browser = Ferrum::Browser.new(window_size: [960, 640])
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
    wait_until { @page.evaluate("!!document.querySelector('#stage .suada-host')?.shadowRoot?.querySelector('section')") }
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
end
