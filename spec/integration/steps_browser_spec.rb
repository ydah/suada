# frozen_string_literal: true

require_relative "../support/chrome"
require "tmpdir"
require "webrick"
require "timeout"
require "fileutils"
require "json"
require "suada"
require "suada/server"

RSpec.describe "step navigation in the browser" do
  def wait_for(&block)
    Timeout.timeout(5) { sleep 0.02 until block.call }
  end

  around do |example|
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    Dir.mktmpdir do |dir|
      @dir = dir
      FileUtils.cp_r(Dir[File.expand_path("../../lib/suada/assets/*", __dir__)], dir)
      File.write(File.join(dir, "suada.css"), ".suada-slide { margin:0; width:100%; height:100%; position:relative }")
      File.write(File.join(dir, "notes.json"), '{"notes":{}}')
      slides = %w[intro outro].map.with_index do |key, index|
        src = "#{key}.html"
        File.write(File.join(dir, src), [1, 2].map do |n|
          %(<section class="suada-slide" data-step="#{n}" data-transition="cut"><h1>#{key} #{n}</h1></section>)
        end.join)
        { key: key, index: index, steps: 2, src: src }
      end
      File.write(File.join(dir, "manifest.json"), JSON.generate(version: 2, slides: slides, canvasWidth: 800, canvasHeight: 450))
      @server = WEBrick::HTTPServer.new(Port: 0, BindAddress: "127.0.0.1", DocumentRoot: dir,
                                       Logger: WEBrick::Log.new(File::NULL), AccessLog: [])
      thread = Thread.new { @server.start }
      begin
        @url = "http://127.0.0.1:#{@server.config[:Port]}"
        @chrome = Chrome.start(timeout: 6)
        @page = @chrome.create_page
        example.run
      ensure
        @chrome&.quit
        @server.shutdown
        thread.join
      end
    end
  end

  def current_title
    @page.evaluate("document.querySelector('#stage .suada-host')?.shadowRoot?.querySelector('h1')?.textContent")
  end

  def open_audience(hash)
    wait_for { @page.evaluate("!!document.querySelector('#audience')?.onclick") }
    @page.at_css("#audience").click
    audience = nil
    wait_for { audience = @chrome.default_context.pages.find { |page| page.url.end_with?("/present.html#{hash}") } }
    # Chrome delays each mouse event by five seconds and holds back a dialog's close event in a hidden tab.
    @page.command("Page.bringToFront")
    audience
  end

  it "lets Space activate the focused stopwatch without toggling the presentation timer" do
    File.write(File.join(@dir, "intro.html"), <<~HTML)
      <section class="suada-slide" data-step="1" data-transition="cut">
        <div class="suada-stopwatch" data-component="stopwatch" data-suada-style="stopwatch"><button type="button" disabled>00:00</button></div>
      </section>
      <section class="suada-slide" data-step="2" data-transition="cut"><h1>Next</h1></section>
    HTML
    @page.go_to("#{@url}/presenter.html#intro")
    wait_for { @page.evaluate("!!(window.clockButton = document.querySelector('#stage .suada-host')?.shadowRoot.querySelector('.suada-stopwatch button:enabled'))") }
    @page.evaluate("clockButton.focus()")
    @page.keyboard.type(:space)
    expect(@page.evaluate("clockButton.ariaPressed")).to eq("true")
    expect(@page.evaluate("document.querySelector('#timer').ariaPressed")).not_to eq("true")
  end

  it "opens a step by its hash, navigates across slides and fetches each fragment once" do
    @page.go_to("#{@url}/#intro/2")
    wait_for { current_title == "intro 2" }
    @page.evaluate("window.steps = []; window.slides = []; addEventListener('suada:stepchange', e => steps.push(e.detail.step)); addEventListener('suada:slidechange', e => slides.push(e.detail.key))")
    @page.keyboard.type(:right)
    wait_for { @page.evaluate("location.hash") == "#outro" }
    @page.keyboard.type(:left)
    wait_for { @page.evaluate("location.hash") == "#intro/2" }
    @page.keyboard.type(:left)
    wait_for { @page.evaluate("location.hash") == "#intro" }
    expect(@page.evaluate("steps")).to eq([1, 2, 1])
    expect(@page.evaluate("slides")).to eq(%w[outro intro])
    expect(@page.evaluate("performance.getEntriesByName(location.origin+'/intro.html').length")).to eq(1)
  end

  it "follows footnotes without leaving a slide and plays media only on its active step" do
    source = File.expand_path("../fixtures/decks/content/deck.md", __dir__)
    Suada.build(source, out: File.join(@dir, "content"))
    @page.go_to("#{@url}/content/#local-content/2")
    wait_for { current_title == "Video" }
    @page.evaluate("window.root = document.querySelector('.suada-host').shadowRoot")
    expect(@page.evaluate("root.querySelector('video').paused")).to be(true)
    @page.keyboard.type(:left)
    wait_for { current_title == "Local content" }
    wait_for { @page.evaluate("root.querySelector('audio')?.currentTime > 0") }
    way_back = "getComputedStyle(root.querySelector('[data-footnote-backref]')).opacity"
    expect(@page.evaluate(way_back)).to eq("0")
    @page.evaluate("root.querySelector('[data-footnote-ref]').click()")
    expect(@page.evaluate("root.activeElement.textContent")).to include("440 Hz")
    expect(@page.evaluate(way_back)).to eq("1")
    expect(@page.evaluate("location.hash")).to eq("#local-content")
    @page.evaluate("root.querySelector('[data-footnote-backref]').click()")
    expect(@page.evaluate("root.activeElement.hasAttribute('data-footnote-ref')")).to be(true)
    @page.evaluate("window.audio = root.querySelector('audio'); audio.loop = true; audio.play()")
    @page.keyboard.type(:right)
    wait_for { current_title == "Video" }
    expect(@page.evaluate("audio.paused")).to be(true)
  end

  it "moves the surviving MathML terms, fades in the product and cuts under reduced motion" do
    source = File.expand_path("../fixtures/decks/math/deck.md", __dir__)
    Suada.build(source, out: File.join(@dir, "math"))
    @page.go_to("#{@url}/math/")
    wait_for { current_title == "Expand" }
    @page.evaluate(<<~JS)
      window.frame = document.querySelector('.suada-host').shadowRoot.querySelector('.suada-frame');
      window.equation = () => frame.lastElementChild.querySelector('math[display="block"]');
      window.x = node => node.getBoundingClientRect().x;
    JS
    original = @page.evaluate("x(equation().querySelector('mi'))")
    duration = @page.evaluate("suadaTimeline.show(0, 2, 1)")
    expect(duration).to be_positive
    expect(@page.evaluate("equation().namespaceURI")).to eq("http://www.w3.org/1998/Math/MathML")
    @page.evaluate("suadaTimeline.seek(0)")
    expect(@page.evaluate("x(equation().querySelector('mi'))")).to be_within(1).of(original)
    expect(@page.evaluate("getComputedStyle(equation().querySelector('mrow > mn')).opacity")).to eq("0")
    @page.evaluate("suadaTimeline.seek(#{duration})")
    expect((@page.evaluate("x(equation().querySelector('mi'))") - original).abs).to be > 1
    expect(@page.evaluate("getComputedStyle(equation().querySelector('mrow > mn')).opacity")).to eq("1")

    @page.command("Emulation.setEmulatedMedia", features: [{name: "prefers-reduced-motion", value: "reduce"}])
    @page.evaluate("suadaTimeline.show(0, 1)")
    expect(@page.evaluate("suadaTimeline.show(0, 2, 1)")).to eq(0)
    expect(@page.evaluate("equation().textContent")).to eq("a2+2ab+b2")
    expect(@page.evaluate("frame.childElementCount")).to eq(1)
    expect(@page.evaluate("frame.getAnimations({subtree:true}).length")).to eq(0)
  end

  def motion_fixture(auto: false)
    File.write(File.join(@dir, "intro.html"), <<~HTML)
      <section class="suada-slide" data-step="1" data-transition="cut">
        <div data-k="same" style="margin-left:5px">First</div>
        <div data-k="origin">Origin</div>
      </section>
      <section class="suada-slide" data-step="2" data-transition="morph" #{'data-auto="110"' if auto}
               style="--suada-morph-duration:2100ms">
        <div data-k="same" style="margin-left:70px">Second</div>
        <div data-k="new" data-from="origin" style="margin-left:50px">Result</div>
      </section>
    HTML
  end

  it "seeks a frozen stagger and its exits in either direction, then resumes keyboard navigation" do
    File.write(File.join(@dir, "intro.html"), <<~HTML)
      <section class="suada-slide" data-step="1">
        <span data-k="sink" data-out="sink">sink</span><span data-k="gone" data-out="none">gone</span>
      </section>
      <section class="suada-slide" data-step="2" data-transition="morph" data-stagger="100">
        <span data-k="one">one</span><span data-k="two">two</span>
      </section>
    HTML
    @page.go_to("#{@url}/")
    wait_for { @page.evaluate("!!window.suadaTimeline") }
    expect(@page.evaluate("suadaTimeline.show(0, 2, 1)")).to eq(430)
    @page.evaluate("window.frame = document.querySelector('.suada-host').shadowRoot.querySelector('.suada-frame')")
    sample = <<~JS
      (() => {
        const [old, next] = frame.children;
        const one = next.querySelector('[data-k=one]'), two = next.querySelector('[data-k=two]');
        return [getComputedStyle(one).opacity, getComputedStyle(two).opacity,
                old.querySelector('[data-k=sink]').getAnimations()[0].effect.getKeyframes()[1].transform,
                getComputedStyle(old.querySelector('[data-k=gone]')).visibility];
      })()
    JS
    @page.evaluate("suadaTimeline.seek(180)")
    midway = @page.evaluate(sample)
    expect(midway[0].to_f).to be_between(0, 1).exclusive
    expect(midway[1]).to eq("0")
    expect(midway[2]).to match(/translateY\(0?\.6em\)/)
    expect(midway[3]).to eq("hidden")
    @page.evaluate("suadaTimeline.seek(500)")
    expect(@page.evaluate(sample)[0..1]).to eq(%w[1 1])
    @page.evaluate("suadaTimeline.seek(180)")
    expect(@page.evaluate(sample)).to eq(midway)
    @page.keyboard.type(:right)
    wait_for { @page.evaluate("location.hash") == "#outro" }
    expect(@page.evaluate("frame.childElementCount")).to eq(1)
  end

  it "morphs matched and derived items at the theme's speed and settles rapid navigation" do
    motion_fixture
    @page.go_to("#{@url}/")
    wait_for { @page.evaluate("location.hash") == "#intro" }
    @page.keyboard.type(:right)
    @page.evaluate("window.root = document.querySelector('#stage .suada-host').shadowRoot")
    wait_for { @page.evaluate(%q{root.querySelector('[data-step="2"] [data-k=same]')?.getAnimations().length}) == 1 }
    result = @page.evaluate(<<~JS)
      Array.from(root.querySelectorAll('[data-step="2"] [data-k]'), el => {
        const effect = el.getAnimations()[0].effect;
        return [effect.getTiming().duration, effect.getKeyframes()[0].transform];
      })
    JS
    expect(result.map(&:first)).to eq([2100, 2100])
    expect(result.first.last).to start_with("translate(-65px")
    @page.keyboard.type(:right)
    wait_for { @page.evaluate("location.hash") == "#outro" }
    expect(@page.evaluate("root.querySelectorAll('.suada-slide').length")).to eq(1)
    expect(@page.evaluate("root.getAnimations().length")).to eq(0)
  end

  it "measures an earlier origin at the viewport scale and restores inline layout after settling" do
    manifest_path = File.join(@dir, "manifest.json")
    manifest = JSON.parse(File.read(manifest_path))
    manifest.fetch("slides").first["steps"] = 3
    File.write(manifest_path, JSON.generate(manifest))
    File.write(File.join(@dir, "intro.html"), <<~HTML)
      <section class="suada-slide" data-step="1"><span data-k="origin" style="margin-left:120px">one</span></section>
      <section class="suada-slide" data-step="2" data-transition="morph" style="--suada-enter-duration:2000ms"><span data-k="other" data-in="rise">two</span></section>
      <section class="suada-slide" data-step="3" data-transition="morph" style="--suada-morph-duration:2000ms">
        <span data-k="result" data-from="origin" data-from-step="1" style="margin-left:20px">three</span>
      </section>
    HTML
    @page.go_to("#{@url}/#intro/2")
    wait_for { @page.evaluate("!!document.querySelector('.suada-host')?.shadowRoot?.querySelector('[data-k=other]')") }
    @page.keyboard.type(:right)
    @page.evaluate("window.frame = document.querySelector('.suada-host').shadowRoot.querySelector('.suada-frame')")
    wait_for { @page.evaluate("frame.querySelector('[data-k=result]')?.getAnimations().length") == 1 }
    expect(@page.evaluate("frame.querySelector('[data-k=result]').getAnimations()[0].effect.getKeyframes()[0].transform")).to start_with("translate(100px")
    @page.evaluate("import('./motion.js').then(m => m.settle(frame))")
    expect(@page.evaluate("getComputedStyle(frame.querySelector('[data-k=result]')).display")).to eq("inline")
    @page.keyboard.type(:left)
    wait_for { @page.evaluate("location.hash") == "#intro/2" }
    expect(@page.evaluate("frame.lastElementChild.querySelector('[data-k=other]').getAnimations()[0].effect.getKeyframes()[0].transform")).to be_nil
  end

  it "waits for the theme and pending fonts before measuring a rapidly requested morph" do
    theme, font = Queue.new, Queue.new
    theme_requested, font_requested = Queue.new, Queue.new
    @server.mount_proc("/suada.css") do |_request, response|
      theme_requested << true
      theme.pop
      response["Content-Type"] = "text/css"
      response.body = ".suada-slide { font: 40px Delayed, monospace; --suada-morph-duration: 3000ms }"
    end
    @server.mount_proc("/delayed.woff2") do |_request, response|
      font_requested << true
      font.pop
      response.status = 404
    end
    index = File.join(@dir, "index.html")
    face = "<style>@font-face { font-family: Delayed; src: url('/delayed.woff2'), local('Arial'), local('DejaVu Sans'); size-adjust: 150% }</style>"
    File.write(index, File.read(index).sub("</head>", "#{face}</head>"))
    File.write(File.join(@dir, "intro.html"), <<~HTML)
      <section class="suada-slide" data-step="1">WWW<span data-k="same">same</span></section>
      <section class="suada-slide" data-step="2" data-transition="morph">W<span data-k="same">same</span></section>
    HTML
    @page.command("Page.navigate", url: "#{@url}/")
    wait_for { !theme_requested.empty? }
    @page.evaluate("window.frame = document.querySelector('.suada-host').shadowRoot.querySelector('.suada-frame')")
    expect(@page.evaluate("frame.childElementCount")).to eq(0)
    theme << true
    wait_for { !font_requested.empty? && @page.evaluate("location.hash") == "#intro" }
    @page.keyboard.type(:right)
    wait_for { @page.evaluate("location.hash") == "#intro/2" }
    expect(@page.evaluate("document.fonts.status")).to eq("loading")
    expect(@page.evaluate("getComputedStyle(frame.lastElementChild).opacity")).to eq("0")
    expect(@page.evaluate("frame.lastElementChild.querySelector('[data-k]').getAnimations().length")).to eq(0)
    font << true
    wait_for { @page.evaluate("frame.lastElementChild.querySelector('[data-k]').getAnimations().length") == 1 }
    result = @page.evaluate(<<~JS)
      (() => {
        const current = frame.lastElementChild, item = current.querySelector('[data-k]');
        const range = document.createRange();
        range.selectNodeContents(current.firstChild);
        const scale = current.getBoundingClientRect().width / current.offsetWidth;
        const expected = 2 * range.getBoundingClientRect().width / scale;
        const first = item.getAnimations()[0].effect.getKeyframes()[0];
        return [parseFloat(first.transform.slice('translate('.length)), expected];
      })()
    JS
    expect(result.first).to be_within(0.1).of(result.last)
  ensure
    theme << true
    font << true
  end

  it "uses static steps when the browser requests reduced motion" do
    motion_fixture
    @page.command("Emulation.setEmulatedMedia", features: [{name: "prefers-reduced-motion", value: "reduce"}])
    @page.go_to("#{@url}/")
    wait_for { @page.evaluate("location.hash") == "#intro" }
    @page.keyboard.type(:right)
    wait_for { @page.evaluate("location.hash") == "#intro/2" }
    expect(@page.evaluate("document.querySelector('.suada-host').shadowRoot.getAnimations().length")).to eq(0)
  end

  it "advances timed steps, skips them on return and cancels a pending advance" do
    motion_fixture(auto: true)
    @page.go_to("#{@url}/")
    wait_for { @page.evaluate("location.hash") == "#intro/2" }
    @page.keyboard.type(:right)
    wait_for { @page.evaluate("location.hash") == "#outro" }
    @page.keyboard.type(:left)
    wait_for { @page.evaluate("location.hash") == "#intro" }
    sleep 0.25
    expect(@page.evaluate("location.hash")).to eq("#intro")
    @page.keyboard.type(:end)
    wait_for { @page.evaluate("location.hash") == "#outro/2" }
  end

  it "redraws adjacent glyphs as one marker, wraps span markers and positions callouts" do
    glyphs = "abc".chars.map.with_index do |char, i|
      %(<span class="suada-g" data-i="#{i}" data-k="g#{i}" data-mark="a">#{char}</span>)
    end.join
    File.write(File.join(@dir, "intro.html"), <<~HTML)
      <section class="suada-slide" data-step="1"><div data-k="target" style="width:30px">old</div></section>
      <section class="suada-slide" data-step="2" data-transition="morph" style="--suada-morph-duration:2000ms">
        <pre data-suada-glyphs data-k="block"><code>#{glyphs}</code></pre>
        <p style="width:4em;font:20px monospace"><span data-k="phrase" data-mark="b">aaaa bbbb</span></p>
        <div data-k="target" style="margin-left:760px;width:30px">new</div>
        <div class="suada-call" data-on="target" data-tone="b" style="width:150px">a label</div>
      </section>
    HTML
    @page.go_to("#{@url}/")
    wait_for { @page.evaluate("location.hash") == "#intro" }
    @page.keyboard.type(:right)
    @page.evaluate("window.root = document.querySelector('#stage .suada-host').shadowRoot")
    wait_for { @page.evaluate("root.querySelector('.suada-call')?.getAnimations()[0]?.effect.getTiming().delay") == 900 }
    expect(@page.evaluate("root.querySelectorAll('.suada-plate').length")).to eq(1)
    expect(@page.evaluate("root.querySelectorAll('.suada-mark[data-tone=a]').length")).to eq(1)
    expect(@page.evaluate("root.querySelectorAll('.suada-mark[data-tone=b]').length")).to eq(2)
    @page.evaluate(<<~JS)
      import('./motion.js').then(async ({decorate, settle}) => {
        const frame = root.querySelector('.suada-frame');
        settle(frame);
        const s = frame.lastElementChild;
        await decorate(s, {scale: s.getBoundingClientRect().width / s.offsetWidth});
        return true;
      })
    JS
    expect(@page.evaluate("root.querySelectorAll('.suada-mark').length")).to eq(3)
    expect(@page.evaluate("root.querySelector('.suada-call').getBoundingClientRect().right <= root.host.getBoundingClientRect().right")).to be(true)
  end

  it "keeps competing callouts inside the frame and off one another" do
    File.write(File.join(@dir, "intro.html"), <<~HTML)
      <section class="suada-slide" data-step="1">
        <div data-k="target" style="width:40px">top</div>
        <div class="suada-call" data-on="target" style="width:150px">first</div>
        <div class="suada-call" data-on="target" style="width:150px">second</div>
      </section>
    HTML
    @page.go_to("#{@url}/")
    wait_for { @page.evaluate("location.hash") == "#intro" }
    @page.evaluate("window.root = document.querySelector('#stage .suada-host').shadowRoot")
    wait_for { @page.evaluate("!!root.querySelector('.suada-call')?.style.top") }
    expect(@page.evaluate(<<~JS)).to be(true)
      (() => {
        const [one, two] = Array.from(root.querySelectorAll('.suada-call'), el => el.getBoundingClientRect());
        return one.top >= root.querySelector('[data-k=target]').getBoundingClientRect().bottom &&
          two.top >= one.bottom && two.bottom <= root.host.getBoundingClientRect().bottom;
      })()
    JS
  end

  it "syncs focus zoom, restores the frame on release and return and outlines under reduced motion" do
    File.write(File.join(@dir, "intro.html"), <<~HTML)
      <section class="suada-slide" data-step="1"><h1>Opening</h1></section>
      <section class="suada-slide" data-step="2" data-transition="cut">
        <pre data-k="block" style="padding:105px"><code><span class="suada-code-line" data-dim>old</span>
        <span class="suada-code-line">new</span></code></pre>
      </section>
    HTML
    @page.go_to("#{@url}/presenter.html#intro/2")
    audience = open_audience("#intro/2")
    both = [@page, audience]
    both.each do |page|
      page.evaluate("window.frame = document.querySelector('#stage .suada-host').shadowRoot.querySelector('.suada-frame')")
    end
    zoomed = "frame.getBoundingClientRect().width > frame.getRootNode().host.getBoundingClientRect().width * 1.5"
    @page.keyboard.type("z")
    wait_for { both.all? { |page| page.evaluate(zoomed) } }
    @page.at_css("#focus-zoom").click
    wait_for { both.none? { |page| page.evaluate(zoomed) } }
    @page.keyboard.type("z")
    wait_for { audience.evaluate(zoomed) }
    @page.at_css("#clear-ink").click
    expect(@page.evaluate(zoomed)).to be(true)
    @page.execute("document.querySelector('#stage').style.width = '85%'")
    wait_for { both.none? { |page| page.evaluate(zoomed) } }
    @page.keyboard.type("z")
    wait_for { audience.evaluate(zoomed) }
    @page.keyboard.type(:left)
    wait_for { both.all? { |page| page.evaluate("location.hash") == "#intro" } }
    expect(both.any? { |page| page.evaluate(zoomed) }).to be(false)
    @page.command("Emulation.setEmulatedMedia", features: [{name: "prefers-reduced-motion", value: "reduce"}])
    @page.keyboard.type(:right)
    wait_for { @page.evaluate("location.hash") == "#intro/2" }
    @page.keyboard.type("z")
    expect(@page.evaluate(zoomed)).to be(false)
    expect(@page.evaluate("getComputedStyle(frame.querySelector('.suada-code-line:not([data-dim])')).outlineStyle")).to eq("solid")
  end

  it "measures marker ink for whole clusters across text nodes" do
    File.write(File.join(@dir, "intro.html"), <<~HTML)
      <section class="suada-slide" data-step="1" style="font:40px Arial;--suada-mark-padding:0">
        <p><span data-k="family" data-mark="a">👩<span>‍👩‍👧‍👦</span></span></p>
        <p><span data-k="flag" data-mark="a">🇯<span>🇵</span></span></p>
        <p><span data-k="accent" data-mark="a">e<span>́</span></span></p>
      </section>
    HTML
    @page.go_to("#{@url}/")
    wait_for { @page.evaluate("!!document.querySelector('#stage .suada-host')?.shadowRoot") }
    @page.evaluate("window.root = document.querySelector('#stage .suada-host').shadowRoot")
    wait_for { @page.evaluate("root.querySelectorAll('.suada-mark').length") == 3 }
    errors = @page.evaluate(<<~JS)
      (() => {
        const canvas = document.createElement('canvas').getContext('2d');
        const section = root.querySelector('section');
        const scale = section.getBoundingClientRect().width / section.offsetWidth;
        return ['family', 'flag', 'accent'].map(key => {
          const span = root.querySelector('[data-k=' + key + ']');
          const {font} = getComputedStyle(span);
          canvas.font = font;
          const metrics = canvas.measureText(span.textContent);
          const range = document.createRange();
          range.selectNodeContents(span);
          const rect = range.getBoundingClientRect();
          const mark = root.querySelector('[data-k="mark:' + key + '/0"]').getBoundingClientRect();
          const left = rect.left - metrics.actualBoundingBoxLeft * scale;
          const top = rect.top + (metrics.fontBoundingBoxAscent - metrics.actualBoundingBoxAscent) * scale;
          const right = rect.right - (metrics.width - metrics.actualBoundingBoxRight) * scale;
          return [mark.left - left, mark.top - top, mark.right - right];
        });
      })()
    JS
    expect(errors.flatten).to all(be_within(1).of(0))
  end

  it "keeps both windows on the manual step when the audience goes back past a timed step" do
    motion_fixture(auto: true)
    manifest_path = File.join(@dir, "manifest.json")
    manifest = JSON.parse(File.read(manifest_path))
    manifest.fetch("slides").first["steps"] = 3
    File.write(manifest_path, JSON.generate(manifest))
    File.open(File.join(@dir, "intro.html"), "a") { |file| file.puts('<section class="suada-slide" data-step="3">Three</section>') }

    @page.go_to("#{@url}/presenter.html#intro/3")
    audience = open_audience("#intro/3")
    audience.keyboard.type(:left)
    wait_for { [@page, audience].all? { |page| page.evaluate("location.hash") == "#intro" } }
    sleep 0.35
    expect([@page, audience].map { |page| page.evaluate("location.hash") }).to eq(%w[#intro #intro])
    audience.keyboard.type(:right)
    wait_for { [@page, audience].all? { |page| page.evaluate("location.hash") == "#intro/2" } }
  end

  it "honors a return to the current slide while the audience is loading a later slide" do
    # Fail the background fetch so that the audience has to load the slide on demand.
    later = File.join(@dir, "outro.html")
    File.rename(later, "#{later}.offline")
    @page.go_to("#{@url}/presenter.html")
    audience = open_audience("#intro")
    [@page, audience].each { |page| wait_for { page.evaluate("performance.getEntriesByName(location.origin + '/outro.html').length") == 1 } }
    File.rename("#{later}.offline", later)
    audience.evaluate(<<~JS)
      (() => {
        const fetchSlide = window.fetch;
        window.fetch = async (...args) => {
          if (args[0] === "outro.html") {
            const body = await (await fetchSlide(...args)).text();
            await new Promise(resolve => window.releaseSlide = resolve);
            return new Response(body);
          }
          return fetchSlide(...args);
        };
        const observer = new BroadcastChannel("suada-sync");
        observer.onmessage = ({data}) => {
          if (data.type === "state" && data.key === "intro" && window.releaseSlide) window.receivedReturn = true;
        };
      })()
    JS
    @page.keyboard.type(:end)
    wait_for { audience.evaluate("!!window.releaseSlide") }
    @page.keyboard.type(:home)
    wait_for { audience.evaluate("!!window.receivedReturn") }
    audience.evaluate("releaseSlide(); new Promise(resolve => setTimeout(resolve, 50))")
    expect([@page, audience].map { |page| page.evaluate("location.hash") }).to eq(%w[#intro #intro])
  end

  it "keeps both windows on the same slide when one acts while it loads the other's slide or receives an old state" do
    # Fail the background fetch so that the audience has to load the slide on demand.
    later = File.join(@dir, "outro.html")
    File.rename(later, "#{later}.offline")
    @page.go_to("#{@url}/presenter.html#intro")
    audience = open_audience("#intro")
    [@page, audience].each { |page| wait_for { page.evaluate("performance.getEntriesByName(location.origin + '/outro.html').length") == 1 } }
    File.rename("#{later}.offline", later)
    audience.evaluate(<<~JS)
      (() => {
        const fetchSlide = window.fetch;
        window.fetch = async (...args) => {
          if (args[0] === "outro.html") await new Promise(resolve => window.releaseSlide = resolve);
          return fetchSlide(...args);
        };
      })()
    JS
    @page.keyboard.type(:end)
    wait_for { audience.evaluate("!!window.releaseSlide") }
    audience.keyboard.type("b")
    wait_for { @page.evaluate("document.querySelector('#blackout').getAttribute('aria-pressed')") == "true" }
    @page.evaluate(<<~JS)
      new BroadcastChannel("suada-sync").postMessage({type: "state", revision: 1, sender: "old", key: "intro", step: 1, direction: 0,
        timer: {elapsed: 0, since: null, sections: {}}, overlay: {black: false, laser: null, strokes: []}})
    JS
    audience.evaluate("releaseSlide(); new Promise(resolve => setTimeout(resolve, 200))")
    expect([@page, audience].map { |page| page.evaluate("location.hash") }).to eq(%w[#outro/2 #outro/2])
  end

  it "keeps the screen awake during a talk and in a fullscreen deck, and again after the tab was hidden" do
    @page.command("Page.addScriptToEvaluateOnNewDocument", source: <<~JS)
      window.locks = [];
      Object.defineProperty(navigator, "wakeLock", {value: {request: async type => {
        const lock = {type, released: false, async release() { this.released = true; }};
        locks.push(lock);
        return lock;
      }}});
    JS
    held = "locks.filter(lock => lock.type === 'screen' && !lock.released).length"
    @page.go_to("#{@url}/presenter.html")
    wait_for { @page.evaluate(held) == 1 }
    @page.evaluate("locks[0].released = true; document.dispatchEvent(new Event('visibilitychange'))")
    wait_for { @page.evaluate("locks.length") == 2 }
    expect(@page.evaluate(held)).to eq(1)
    @page.go_to("#{@url}/index.html")
    wait_for { @page.evaluate("location.hash") == "#intro" }
    expect(@page.evaluate("locks.length")).to eq(0)
    @page.evaluate("Object.defineProperty(document, 'fullscreenElement', {configurable: true, value: document.body}); document.dispatchEvent(new Event('fullscreenchange'))")
    wait_for { @page.evaluate(held) == 1 }
    @page.evaluate("Object.defineProperty(document, 'fullscreenElement', {value: null}); document.dispatchEvent(new Event('fullscreenchange'))")
    wait_for { @page.evaluate(held).zero? }
  end

  it "shows speaker notes above the controls on laptop and phone screens" do
    File.write(File.join(@dir, "notes.json"), JSON.generate(notes: { intro: "Welcome the audience." }))
    [[1280, 700], [390, 844]].each do |width, height|
      @page.command("Emulation.setDeviceMetricsOverride", width:, height:, deviceScaleFactor: 1, mobile: false)
      @page.go_to("#{@url}/presenter.html")
      wait_for { @page.evaluate("document.querySelector('#notes').textContent !== ''") }
      notes, controls = @page.evaluate("[document.querySelector('#notes').getBoundingClientRect().bottom, document.querySelector('footer').getBoundingClientRect().top]")
      expect(notes).to be <= controls
      expect(@page.evaluate("document.documentElement.scrollWidth <= innerWidth")).to be(true)
    end
  ensure
    @page.command("Emulation.clearDeviceMetricsOverride")
  end

  it "asks before Escape ends the presentation" do
    @page.go_to("#{@url}/presenter.html")
    audience = open_audience("#intro")
    ended = "document.body.textContent.includes('Presentation ended.')"
    2.times do
      @page.keyboard.type(:escape)
      wait_for { @page.evaluate("!!document.querySelector('#confirm-end[open]')") }
      expect(@page.evaluate("document.activeElement.textContent")).to eq("Keep presenting")
      @page.keyboard.type("b")
      @page.keyboard.type(:escape)
      wait_for { @page.evaluate("!document.querySelector('#confirm-end[open]')") }
    end
    expect(@page.evaluate("document.querySelector('#stage').classList.contains('blackout')")).to be(false)
    expect([@page, audience].map { |page| page.evaluate(ended) }).to eq([false, false])
    audience.evaluate("window.close = () => {}")
    @page.evaluate("window.close = () => {}")
    @page.keyboard.type(:escape)
    wait_for { @page.evaluate("!!document.querySelector('#confirm-end[open]')") }
    @page.at_css("#confirm-end [value=end]").click
    wait_for { [@page, audience].all? { |page| page.evaluate(ended) } }
  end

  it "syncs blackout, drawings and the laser and provides jump, notes zoom, and shortcut help" do
    file = File.join(@dir, "manifest.json")
    manifest = JSON.parse(File.read(file))
    manifest["sections"] = [{name: "Opening", start: 0, end: 0, plannedMs: 500}]
    File.write(file, JSON.generate(manifest))
    @page.go_to("#{@url}/presenter.html")
    audience = open_audience("#intro")
    @page.at_css("#timer").click
    wait_for { @page.evaluate("document.querySelector('#agenda li')?.dataset.pace") == "over" }
    @page.at_css("#timer").click
    @page.keyboard.type("b")
    wait_for { audience.evaluate("document.querySelector('#stage').classList.contains('blackout')") }
    @page.keyboard.type(".")
    wait_for { !audience.evaluate("document.querySelector('#stage').classList.contains('blackout')") }
    expect(@page.evaluate("document.querySelector('#now').textContent")).to match(/\A\d{2}:\d{2}/)
    @page.at_css("#laser").click
    @page.execute("const layer = document.querySelector('#ink'); const box = layer.getBoundingClientRect(); layer.dispatchEvent(new PointerEvent('pointermove', {clientX:box.left+box.width/2, clientY:box.top+box.height/2}))")
    wait_for { audience.evaluate("Math.abs(Number(document.querySelector('#ink circle')?.getAttribute('cx')) - 500) <= 2") }
    @page.at_css("#draw").click
    @page.execute(<<~JS)
      (() => {
        const layer = document.querySelector('#ink'), box = layer.getBoundingClientRect();
        for (const [name, x] of [['pointerdown', .2], ['pointermove', .4], ['pointerup', .6]]) {
          layer.dispatchEvent(new PointerEvent(name, {clientX:box.left+box.width*x, clientY:box.top+box.height*x, pointerId:1}));
        }
      })()
    JS
    wait_for { audience.evaluate("document.querySelectorAll('#ink polyline').length") == 1 }
    @page.keyboard.type("2", :enter)
    wait_for { audience.evaluate("location.hash") == "#outro" }
    expect(audience.evaluate("document.querySelectorAll('#ink polyline').length")).to eq(0)
    before = @page.evaluate("parseFloat(getComputedStyle(document.querySelector('#notes')).fontSize)")
    @page.at_css("#notes-larger").click
    expect(@page.evaluate("parseFloat(getComputedStyle(document.querySelector('#notes')).fontSize)")).to be > before
    @page.keyboard.type("?")
    expect(@page.evaluate("document.querySelector('#shortcuts').open")).to be(true)
    @page.keyboard.type(:escape)
    expect(@page.evaluate("document.querySelector('#shortcuts').open")).to be(false)
  end

  it "follows a remote controller across isolated browser contexts and restores a reconnecting viewer" do
    path = File.join(@dir, "intro.html")
    question = <<~HTML
      <div data-component="reveal" data-suada-style="interactive">
        <p>Two plus two?</p><button hidden>Show answer</button><p>Four</p>
      </div>
    HTML
    File.write(path, File.read(path).sub("</section>", "#{question}</section>"))
    manifest_path = File.join(@dir, "manifest.json")
    manifest = JSON.parse(File.read(manifest_path))
    Dir.mkdir(File.join(@dir, "slides"))
    manifest.fetch("slides").each do |slide|
      src = slide.fetch("src")
      slide["src"] = "slides/#{src}"
      FileUtils.mv(File.join(@dir, src), File.join(@dir, slide["src"]))
    end
    File.write(manifest_path, JSON.generate(manifest))
    session = Suada::RemoteSession.new(@server, @dir)
    @server.mount_proc("/r") { |req, res| session.serve(req, res) }
    urls = session.links(@url)
    viewer = @chrome.contexts.create.create_page
    @page.go_to(urls.fetch(:controller))
    viewer.go_to(urls.fetch(:viewer))
    wait_for { @page.evaluate("document.querySelector('#audience')?.onclick !== null") && viewer.evaluate("location.hash") == "#intro" }
    answer = "document.querySelector('#stage .suada-host').shadowRoot.querySelector('[data-component=reveal] p:last-child')"
    expect(viewer.evaluate("#{answer}.hidden")).to be(true)
    viewer.evaluate("#{answer}.previousElementSibling.click()")
    expect(viewer.evaluate("#{answer}.hidden")).to be(false)
    expect(@page.evaluate("#{answer}.hidden")).to be(true)
    @page.keyboard.type(:right)
    wait_for { viewer.evaluate("location.hash") == "#intro/2" }
    viewer.keyboard.type(:right)
    expect(viewer.evaluate("location.hash")).to eq("#intro/2")
    @page.keyboard.type("b")
    wait_for { viewer.evaluate("document.querySelector('#stage').classList.contains('blackout')") }
    viewer.go_to(urls.fetch(:viewer))
    wait_for { viewer.evaluate("location.hash") == "#intro/2" && viewer.evaluate("document.querySelector('#stage').classList.contains('blackout')") }
    expect(viewer.evaluate("performance.getEntriesByType('resource').some(e => new URL(e.name).pathname.endsWith('/notes.json'))")).to be(false)
    @page.at_css("#end").click
    wait_for { viewer.evaluate("document.body.textContent.includes('Presentation ended.')") }
  end

  it "shows all slides and the planned time in the presenter" do
    path = File.join(@dir, "manifest.json")
    File.write(path, JSON.generate(JSON.parse(File.read(path)).merge(plannedDurationMs: 1000)))
    @page.go_to("#{@url}/presenter.html")
    wait_for { @page.evaluate("document.querySelector('#clock').textContent") == "0:00 / 0:01" }
    audience = open_audience("#intro")
    @page.keyboard.type("o")
    wait_for { @page.evaluate("document.activeElement.getAttribute('aria-current')") == "true" }
    @page.keyboard.type("o")
    expect(@page.evaluate("document.querySelector('#overview').open")).to be(false)
    @page.at_css("#overview-toggle").click
    @page.at_css("#overview form button").click
    expect(@page.evaluate("document.querySelector('#overview').open")).to be(false)
    @page.at_css("#overview-toggle").click
    @page.keyboard.type(:right)
    expect(audience.evaluate("location.hash")).to eq("#intro")
    @page.keyboard.type(:enter)
    wait_for { audience.evaluate("location.hash") == "#outro" }
    expect(@page.evaluate("document.querySelector('#overview').open")).to be(false)
    expect(@page.evaluate("document.querySelector('#clock').hasAttribute('data-over')")).to be(false)
    @page.at_css("#timer").click
    wait_for { @page.evaluate("document.querySelector('#clock').hasAttribute('data-over')") }
  end

  it "keeps the timer over a reload and leaves Space to it after a click on another button" do
    @page.go_to("#{@url}/presenter.html")
    wait_for { @page.evaluate("document.querySelector('#now').textContent") != "" }
    @page.at_css("#blackout").click
    @page.keyboard.type(:space)
    wait_for { @page.evaluate("document.querySelector('#clock').textContent") == "0:01" }
    expect(@page.evaluate("document.querySelector('#stage').classList.contains('blackout')")).to be(true)
    @page.refresh
    wait_for { @page.evaluate("document.querySelector('#timer').textContent") == "Pause timer" }
    expect(@page.evaluate("document.querySelector('#clock').textContent")).not_to eq("0:00")
    expect(@page.evaluate("document.querySelector('#reset-timer').hidden")).to be(true)
    @page.keyboard.type(:space)
    wait_for { !@page.evaluate("document.querySelector('#reset-timer').hidden") }
    @page.at_css("#reset-timer").click
    wait_for { @page.evaluate("document.querySelector('#clock').textContent") == "0:00" }
    @page.keyboard.type(:space)
    wait_for { @page.evaluate("document.querySelector('#clock').textContent") == "0:01" }
    @page.go_to("about:blank")
    @page.go_to("#{@url}/presenter.html")
    wait_for { @page.evaluate("document.querySelector('#now').textContent") != "" }
    expect(@page.evaluate("['#clock', '#timer'].map(id => document.querySelector(id).textContent)")).to eq(["0:00", "Start timer"])
  end

  it "synchronizes the step within a slide and previews the following step" do
    @page.go_to("#{@url}/presenter.html")
    wait_for { @page.evaluate("document.querySelector('#next .suada-host')?.shadowRoot?.querySelector('h1')?.textContent") == "intro 2" }
    audience = open_audience("#intro")
    @page.keyboard.type(:right)
    wait_for { audience.evaluate("location.hash") == "#intro/2" }
    expect(@page.at_css("#position").text).to include("2 / 2")
  end
end
