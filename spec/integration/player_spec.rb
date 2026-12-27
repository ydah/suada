# frozen_string_literal: true

require_relative "../support/chrome"
require "suada"
require "suada/emitter/static"
require "timeout"
require "tmpdir"
require "webrick"

RSpec.describe "reading a built deck in the browser" do
  def wait_for(&condition)
    Timeout.timeout(6) { sleep 0.02 until condition.call }
  end

  def shown?(key)
    @page.evaluate("Suada.state().key") == key
  end

  def swipe(from, to)
    @page.command("Input.dispatchTouchEvent", type: "touchStart", touchPoints: [from])
    @page.command("Input.dispatchTouchEvent", type: "touchMove", touchPoints: [to])
    @page.command("Input.dispatchTouchEvent", type: "touchEnd", touchPoints: [])
  end

  around do |example|
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    Dir.mktmpdir do |dir|
      @dir = dir
      deck = File.join(dir, "deck.md")
      File.write(File.join(dir, "later.svg"), '<svg xmlns="http://www.w3.org/2000/svg" width="30" height="20"></svg>')
      File.write(deck, <<~MD)
        # 最初

        ---

        <!-- {"key":"second"} -->
        # Second

        ![Later](later.svg)

        ---

        <!-- {"key":"third"} -->
        # Third

        ---

        <!-- {"key":"fourth"} -->
        # Fourth
      MD
      @deck = Suada.compile(deck)
      out = File.join(dir, "dist")
      Suada::Emitter::Distribution.write(@deck, out:, cover: false)
      server = WEBrick::HTTPServer.new(Port: 0, BindAddress: "127.0.0.1", DocumentRoot: out,
                                       Logger: WEBrick::Log.new(File::NULL), AccessLog: [])
      thread = Thread.new { server.start }
      browser = Chrome.start(window_size: [900, 600], timeout: 8)
      begin
        @page = browser.create_page
        @page.go_to("http://127.0.0.1:#{server.config.fetch(:Port)}/")
        wait_for { @page.evaluate("!!window.suadaTimeline") }
        example.run
      ensure
        browser.quit
        server.shutdown
        thread.join
      end
    end
  end

  it "prints every slide on its own page and then restores the viewer" do
    @page.evaluate("window.print = () => { window.printed = true; }; true")
    @page.keyboard.type([:control, "p"])
    wait_for { @page.evaluate("window.printed === true") }
    expect(@page.evaluate("[...document.querySelectorAll('#print .suada-host')].map(host => host.shadowRoot.querySelector('.slot-title').textContent)"))
      .to eq(%w[最初 Second Third Fourth])
    # Chrome sends afterprint once the PDF is ready.
    pdf = @page.pdf(encoding: :binary, preferCSSPageSize: true)
    expect(pdf.scan(%r{/Type\s*/Page\b}).size).to eq(4)
    expect(@page.evaluate("document.querySelector('#print')")).to be_nil
    expect(shown?("slide-1")).to be(true)
  end

  it "asks for every file of the first slide at once and for nothing twice" do
    modules = %w[viewer.js motion.js]
    files = ["suada.css", "manifest.json", Suada::Manifest.for(@deck).dig(:slides, 0, :src)]
    entries = @page.evaluate("performance.getEntriesByType('resource').map(entry => [entry.name.split('/').slice(3).join('/'), entry.initiatorType])")
    expect(entries.select { |name, _| files.include?(name) }).to match_array(files.map { |name| [name, "link"] })
    expect(entries.map(&:first) & modules).to match_array(modules)
    expect((entries.map(&:first) - ["favicon.ico"]).tally.values).to all(eq(1))
    expect(@page.css("link[rel=modulepreload]").map { |link| link.attribute("href") }).to eq(modules)
    single = File.join(@dir, "one.html")
    Suada::Emitter::Static.single_file(@deck, single)
    expect(File.read(single)).not_to match(/<link rel="\w*preload"/)
  end

  it "loads only the next slide and its images ahead of time" do
    resources = "performance.getEntriesByType('resource').map(entry => entry.name)"
    wait_for { @page.evaluate("#{resources}.some(name => name.endsWith('-later.svg'))") }
    slides = @page.evaluate("#{resources}.filter(name => name.includes('/slides/'))")
    expect(slides.map { |name| File.basename(name) }).to eq(%w[000-slide-1.html 001-second.html])
  end

  it "turns pages with horizontal swipes and leaves other gestures alone" do
    @page.command("Emulation.setTouchEmulationEnabled", enabled: true)
    swipe({ x: 300, y: 300 }, { x: 280, y: 100 })
    swipe({ x: 300, y: 300 }, { x: 270, y: 300 })
    swipe({ x: 600, y: 300 }, { x: 300, y: 320 })
    wait_for { shown?("second") }
    swipe({ x: 300, y: 300 }, { x: 600, y: 320 })
    wait_for { shown?("slide-1") }
  end

  it "opens the slide overview from the keyboard and jumps to the focused slide" do
    @page.keyboard.type("o")
    wait_for { @page.evaluate("document.querySelector('#overview button')?.textContent") == "1. 最初" }
    expect(@page.evaluate("document.activeElement.getAttribute('aria-current')")).to eq("true")
    expect(@page.evaluate("document.querySelectorAll('#overview [aria-current=true]').length")).to eq(1)
    2.times { @page.keyboard.type(:right) }
    expect(shown?("slide-1")).to be(true)
    @page.keyboard.type(:enter)
    wait_for { shown?("third") }
    expect(@page.evaluate("document.querySelector('#overview').open")).to be(false)
    @page.at_css("#overview-toggle").click
    expect(@page.evaluate("document.activeElement.dataset.slideKey")).to eq("third")
    @page.keyboard.type("o")
    expect(@page.evaluate("document.querySelector('#overview').open")).to be(false)
    @page.keyboard.type("o")
    @page.at_css("#overview form button").click
    expect(@page.evaluate("document.querySelector('#overview').open")).to be(false)
    expect(shown?("third")).to be(true)
  end

  it "groups the overview by section and moves between its uneven rows" do
    path = File.join(@dir, "parts.md")
    slides = ["Intro", nil, "Design", nil, nil, nil, "End"].each_with_index.map { |name, i| "#{%(<!-- {"section":"#{name}"} -->\n) if name}# S#{i + 1}" }
    File.write(path, slides.join("\n\n---\n\n"))
    Suada::Emitter::Distribution.write(Suada.compile(path), out: File.join(@dir, "dist/parts"), cover: false)
    @page.go_to(URI.join(@page.evaluate("location.href"), "/parts/index.html").to_s)
    wait_for { @page.evaluate("!!window.suadaTimeline") }
    @page.keyboard.type("o")
    wait_for { @page.evaluate("document.querySelector('#overview').open") }
    rows = @page.evaluate("[...document.querySelectorAll('#overview li')].map(item => item.firstChild.localName === 'h2' ? item.textContent : 0)")
    expect(rows).to eq(["Intro", 0, 0, "Design", 0, 0, 0, 0, "End", 0])
    columns = @page.evaluate("(buttons => buttons.filter(b => b.offsetTop === buttons[2].offsetTop).length)([...document.querySelectorAll('#overview li button')])")
    expect(columns).to eq(3)
    focused = -> { @page.evaluate("document.activeElement.dataset.slideKey") }
    path = %i[right down down up up].map { |key| @page.keyboard.type(key) && focused.call }
    expect(path).to eq(%w[s2 s4 s6 s3 s1])
    @page.keyboard.type(:up)
    expect(focused.call).to eq("s1")
  end

  it "advances with Space except on a focused control" do
    @page.keyboard.type(:space)
    wait_for { shown?("second") }
    @page.keyboard.type(%i[shift space])
    wait_for { shown?("slide-1") }
    @page.evaluate("document.querySelector('[data-to=next]').focus()")
    @page.keyboard.type(:space)
    wait_for { shown?("second") }
    sleep 0.1
    expect(shown?("second")).to be(true)
  end

  it "counts steps in the language of a Japanese deck and keeps the links large enough to tap" do
    path = File.join(@dir, "ja.md")
    File.write(path, "---\nlang: ja\n---\n# 計画\n\n+++ {carry}\n\n本文\n")
    Suada::Emitter::Distribution.write(Suada.compile(path), out: File.join(@dir, "dist/ja"), cover: false, reader: true)
    @page.go_to(URI.join(@page.evaluate("location.href"), "/ja/index.html#slide-1/2").to_s)
    wait_for { @page.evaluate("document.querySelector('#position').textContent") == "1 / 1 · ステップ 2 / 2" }
    expect(@page.evaluate("[...document.querySelectorAll('nav a')].map(link => link.getBoundingClientRect().height)")).to all(be >= 24)
    @page.go_to(URI.join(@page.evaluate("location.href"), "/ja/read.html").to_s)
    @page.evaluate("const query = document.querySelector('#reader input'); query.value = '本文'; query.dispatchEvent(new Event('input'))")
    expect(@page.at_css("#reader output").text).to eq("1 ステップ")
  end

  it "tells a screen reader the title of the slide that comes on screen" do
    @page.keyboard.type(:right)
    wait_for { @page.evaluate("document.querySelector('#slide-title').textContent") == "Second" }
    status = @page.command("Accessibility.getFullAXTree").fetch("nodes").select { |node| node.dig("role", "value") == "status" }
    expect(status.map { |node| node.fetch("properties").find { |item| item["name"] == "live" }&.dig("value", "value") }).to eq(%w[polite polite])
    expect(@page.evaluate("document.documentElement.scrollWidth <= innerWidth && document.documentElement.scrollHeight <= innerHeight")).to be(true)
  end

  it "hides unused controls only where they cover the slide" do
    opacity = -> { @page.evaluate("Number(getComputedStyle(document.querySelector('nav')).opacity)") }
    resize = ->(width, height) { @page.command("Emulation.setDeviceMetricsOverride", width:, height:, deviceScaleFactor: 1, mobile: false) }
    resize.call(1280, 720)
    wait_for { opacity.call.zero? }
    @page.keyboard.type(:right)
    wait_for { shown?("second") }
    expect(opacity.call).to eq(0)
    @page.keyboard.type(:tab)
    wait_for { opacity.call == 1 }
    @page.evaluate("document.activeElement.blur()")
    wait_for { opacity.call.zero? }
    @page.mouse.move(x: 200, y: 200)
    wait_for { opacity.call == 1 }
    resize.call(600, 900)
    sleep 3
    expect(opacity.call).to eq(1)
  end

  it "follows the system color scheme in the reading page but prints in light colors" do
    file = File.join(@dir, "read.html")
    File.write(file, Suada::Emitter::Static.reader(@deck))
    @page.go_to("file://#{file}")
    background = lambda do |media|
      @page.command("Emulation.setEmulatedMedia", media:, features: [{ name: "prefers-color-scheme", value: "dark" }])
      @page.evaluate("getComputedStyle(document.querySelector('#reader')).backgroundColor.match(/\\d+/)[0]").to_i
    end
    expect(background.call("screen")).to be < 60
    expect(background.call("print")).to eq(255)
    expect(@page.evaluate("document.querySelector('h1').getBoundingClientRect().left === document.querySelector('h2').getBoundingClientRect().left")).to be(true)
  end

  it "keeps marks, inline code, tasks, line numbers and the colors of code in the reading page" do
    path = File.join(@dir, "marks.md")
    File.write(path, "# A\n\n[word]{mark=a} `code`\n\n- [x] Done\n- Plain\n\n```ruby {lines}\na = 1\n```\n\n```ruby {glyphs mark-a=2}\nb = 2 + 3\n```\n")
    file = File.join(@dir, "read.html")
    File.write(file, Suada::Emitter::Static.reader(Suada.compile(path)))
    @page.go_to("file://#{file}")
    expect(@page.evaluate("getComputedStyle(document.querySelector('[data-mark=a]')).backgroundColor")).to eq("rgb(255, 219, 113)")
    expect(@page.evaluate("getComputedStyle(document.querySelector('.suada-code-line'), '::before').content")).to include("1")
    expect(@page.evaluate("getComputedStyle(document.querySelector('p > code')).backgroundColor")).not_to eq("rgba(0, 0, 0, 0)")
    expect(@page.evaluate("[...document.querySelectorAll('li')].map(item => getComputedStyle(item).listStyleType)")).to eq(%w[none disc])
    colors = [%w[screen light], %w[screen dark], %w[print dark]].map do |media, scheme|
      @page.command("Emulation.setEmulatedMedia", media:, features: [{ name: "prefers-color-scheme", value: scheme }])
      @page.evaluate("['.highlight .mi', '.highlight [data-mark]'].map(name => getComputedStyle(document.querySelector(name)).color)")
    end
    expect(colors).to eq([["rgb(107, 81, 19)", "rgb(32, 36, 31)"], ["rgb(233, 201, 137)", "rgb(32, 36, 31)"], ["rgb(107, 81, 19)", "rgb(32, 36, 31)"]])
  end

  it "offers the overview in a single-file deck" do
    file = File.join(@dir, "talk.html")
    Suada::Emitter::Static.single_file(@deck, file)
    @page.go_to("file://#{file}")
    wait_for { @page.evaluate("!!window.suadaTimeline") }
    @page.at_css("#overview-toggle").click
    @page.at_css('#overview [data-slide-key="fourth"]').click
    wait_for { shown?("fourth") }
  end
end
