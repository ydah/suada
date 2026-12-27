# frozen_string_literal: true

require "tmpdir"
require "open3"
require "timeout"
require_relative "../support/chrome"
require "suada/cli"

RSpec.describe "static exports" do
  around do |example|
    Dir.mktmpdir do |directory|
      @dir = directory
      @path = File.join(directory, "deck.md")
      File.write(@path, <<~MARKDOWN)
        # Offline &amp; accessible

        First step description.
        <!-- A confidential reminder. -->
        +++
        # Final frame

        - Final item

        ---

        # Second slide

        ```html
        </script>
        ```
      MARKDOWN
      example.run
    end
  end

  def single_file
    Open3.capture3(RbConfig.ruby, File.expand_path("../../exe/suada", __dir__), "build", @path,
                   "--single-file", "talk.html", chdir: @dir)
  end

  it "publishes searchable HTML for all steps and metadata from the opening step" do
    output = File.join(@dir, "dist")
    Suada.build(@path, out: output)
    index = Nokogiri::HTML5(File.read(File.join(output, "index.html")))
    expect(index.at_css('meta[property="og:title"]')&.[]("content")).to eq("Offline & accessible")
    expect(index.at_css('meta[property="og:description"]')&.[]("content")).to include("First step description.")
    outline = Nokogiri::HTML5(File.read(File.join(output, index.at_css('a[href="outline.html"]')["href"])))
    expect(outline.css("main h2").size).to eq(2)
    expect(outline.at_css("li").text).to eq("Final item")
    expect(outline.text).to include("First step description.", "</script>")
    expect(outline.text).not_to include("confidential")
  end

  it "exports only the requested offline file and refuses to overwrite unrelated HTML" do
    _, err, status = single_file
    expect(status.exitstatus).to eq(0), err
    expect(Dir.children(@dir).sort).to eq(%w[deck.md talk.html])
    path = File.join(@dir, "talk.html")
    expect(File.read(path)).not_to include("confidential")
    expect(single_file.last.exitstatus).to eq(0)
    File.write(path, "unrelated")
    expect(single_file.last.exitstatus).to eq(2)
    expect(File.read(path)).to eq("unrelated")
  end

  it "keeps an unrelated outline when upgrading an existing distribution" do
    output = File.join(@dir, "dist")
    deck = Suada.compile(@path)
    Suada::Emitter::Distribution.write(deck, out: output, cover: false)
    outline = File.join(output, "outline.html")
    File.write(outline, "my outline")
    expect { Suada::Emitter::Distribution.write(deck, out: output, cover: false) }
      .to raise_error(Suada::UsageError, /existing file/)
    expect(File.read(outline)).to eq("my outline")
  end

  it "escapes embedded JSON even when a title contains an HTML script end tag" do
    File.write(@path, "# `</sCrIpT>`")
    _, err, status = single_file
    expect(status.exitstatus).to eq(0), err
    doc = Nokogiri::HTML5(File.read(File.join(@dir, "talk.html")))
    expect(doc.css("script").size).to eq(2)
    expect(JSON.parse(doc.at_css("#suada-deck").text)["title"]).to eq("</sCrIpT>")
  end

  it "keeps thumbnails, final-step semantics and optional notes together in the handout" do
    deck = Suada.compile(@path)
    thumbnails = ["data:image/png;base64,ONE", "data:image/png;base64,TWO"]
    html = Suada::Emitter::Static.handout(deck, thumbnails: thumbnails)
    doc = Nokogiri::HTML5(html)
    expect(doc.css("section h2").map(&:text)).to eq(["Final frame", "Second slide"])
    expect(doc.css("section img").map { |img| img["src"] }).to eq(thumbnails)
    expect(doc.at_css("li").text).to eq("Final item")
    expect(html).not_to include("First step description.", "confidential")
    expect(html).not_to include("SUADA_PRIVATE_SPEAKER_NOTES")
    expect(Suada::Emitter::Static.handout(deck, thumbnails:, notes: true))
      .to include("A confidential reminder.", "SUADA_PRIVATE_SPEAKER_NOTES")
  end

  it "rejects note-bearing exports even when publishing from a deck without notes" do
    File.write(@path, "# Public talk")
    output = File.join(@dir, "dist")
    deck = Suada.compile(@path)
    Suada::Emitter::Distribution.write(deck, out: output, cover: false)
    File.binwrite(File.join(output, "prior.pdf"), ("x" * 65_532) + "SUADA_PRIVATE_SPEAKER_NOTES")
    _, err, status = Open3.capture3(RbConfig.ruby, File.expand_path("../../exe/suada", __dir__),
                                    "publish", @path, "--dir", output, "--", RbConfig.ruby, "-e", "exit 7", chdir: @dir)
    expect(status.exitstatus).to eq(1)
    expect(err).to include("prior.pdf")
  end

  it "pairs the text and image of each selected handout frame in source order" do
    File.write(@path, <<~MD)
      <!-- {"key":"calc"} -->
      # Start
      +++
      # Working
      Intermediate equation.
      <!-- Private hint -->
      +++
      # Answer

      ---

      <!-- {"key":"finish"} -->
      # End
    MD
    File.write(File.join(@dir, "suada.yml"), <<~YAML)
      editions:
        talk:
          purpose: stage
          include: [calc, finish]
          keyframes: {calc: [2, 3]}
    YAML
    allow(Suada::BrowserOutput).to receive(:each_image) do |rendered, _, steps:, quick:, finish:, &capture|
      expect(quick).to be(false)
      Suada::BrowserOutput.selected_steps(rendered, steps).each do |slide, step|
        capture.call(slide, step, "#{slide.number}/#{step.number}")
      end
      finish.call(nil)
    end
    target = File.join(@dir, "handout.html")
    {
      "last" => [%w[Answer End], %w[1/3 2/1]],
      "keyframes" => [%w[Working Answer End], %w[1/2 1/3 2/1]],
      "all" => [%w[Start Working Answer End], %w[1/1 1/2 1/3 2/1]]
    }.each do |mode, (headings, images)|
      expect(Suada::CLI.start(%W[export handout #{@path} --edition talk --steps #{mode} --notes -o #{target}])).to eq(0)
      doc = Nokogiri::HTML5(File.read(target))
      expect(doc.css("section h2").map(&:text)).to eq(headings)
      expect(doc.css("section img").map { |img| img["src"].split(",").last.unpack1("m0") }).to eq(images)
      expect(doc.text.include?("Intermediate equation.")).to eq(mode != "last")
      expect(doc.text.scan("Private hint").size).to eq(1)
    end
  end

  it "captures each step for HTML handouts without publishing notes" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    target = File.join(@dir, "handout.html")
    expect(Suada::CLI.start(%W[export handout #{@path} --steps all -o #{target}])).to eq(0)
    doc = Nokogiri::HTML5(File.read(target))
    images = doc.css("section img").map { |img| img["src"] }
    expect(images.uniq.size).to eq(3)
    expect(images).to all(start_with("data:image/png;base64,iVBOR"))
    expect(doc.text).to include("First step description.", "Final item")
    expect(doc.text).not_to include("confidential")
  end

  it "explains why a directory build that is opened as a file shows no slide" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    browser = Chrome.start
    page = browser.create_page
    messages = %w[en ja].map do |lang|
      File.write(File.join(@dir, "#{lang}.md"), "---\nlang: #{lang}\n---\n# Title\n")
      Suada.build(File.join(@dir, "#{lang}.md"), out: File.join(@dir, lang))
      page.go_to("file://#{@dir}/#{lang}/index.html")
      page.at_css("#error:not([hidden])").text
    end
    expect(messages).to match([/through a web server.*--single-file/, /Web サーバー.*--single-file/])
    _, err, status = single_file
    expect(status.exitstatus).to eq(0), err
    page.go_to("file://#{@dir}/talk.html")
    expect(page.at_css("#error:not([hidden])")).to be_nil
  ensure
    browser&.quit
  end

  it "opens over file:// and can advance with its source directory removed" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    %w[layouts fonts css].each { |name| Dir.mkdir(File.join(@dir, name)) }
    File.write(File.join(@dir, "layouts", "photo.html"), <<~HTML)
      <section><h1><slot name="title" accepts="inline" arity="1"></slot></h1>
        <slot name="body" accepts="blocks" arity="0..*"></slot>
        <slot name="photo" accepts="image" arity="0..1"></slot><slot name="code" accepts="code" arity="0..1"></slot>
        <slot name="media" accepts="media" arity="0..1"></slot>
      </section>
    HTML
    image = File.join(@dir, "photo 1.svg")
    font = File.join(@dir, "fonts", "demo.woff2")
    FileUtils.cp(File.expand_path("../../site/public/fonts/bricolage-latin.woff2", __dir__), font)
    File.write(image, '<svg xmlns="http://www.w3.org/2000/svg" width="30" height="20"></svg>')
    File.write(File.join(@dir, "css", "font.css"), <<~CSS)
      @font-face { font-family: Demo; src: url(../fonts/demo.woff2) }
      h1 { font-family: Demo }
    CSS
    audio = File.join(@dir, "clip.wav")
    File.binwrite(audio, ["RIFF", 38, "WAVEfmt ", 16, 1, 1, 8000, 8000, 1, 8, "data", 2, 128, 128].pack("a4Va8VvvVVvva4VCC"))
    markdown = File.read(@path).sub("First step description.", "![Photo](photo%201.svg)\n\n![Audio](clip.wav)")
    File.write(@path, "<!-- {\"background\":\"photo%201.svg\"} -->\n" + markdown)
    _, err, status = single_file
    expect(status.exitstatus).to eq(0), err
    File.unlink(@path, image, font, audio)
    browser = Chrome.start
    page = browser.create_page
    page.go_to("file://#{@dir}/talk.html")
    Timeout.timeout(8) { sleep 0.02 until page.evaluate("!!window.suadaTimeline") }
    expect(page.evaluate("document.title")).to eq("Offline & accessible")
    expect(page.evaluate("document.querySelector('.suada-host').shadowRoot.querySelector('img').naturalWidth")).to eq(30)
    expect(page.evaluate("getComputedStyle(document.querySelector('.suada-host').shadowRoot.querySelector('section')).backgroundImage"))
      .to start_with('url("data:image/svg+xml;base64,')
    duration = page.evaluate(<<~JS)
      (async () => {
        const audio = document.querySelector(".suada-host").shadowRoot.querySelector("audio");
        await new Promise((resolve, reject) => {
          audio.onloadedmetadata = resolve;
          audio.onerror = () => reject(new Error(audio.error.message));
          audio.load();
        });
        return audio.duration;
      })()
    JS
    expect(duration).to be > 0
    expect(page.evaluate("(async () => (await document.fonts.load('16px Demo')).length)()")).to eq(1)
    page.at_css('[data-to="next"]').click
    Timeout.timeout(5) { sleep 0.02 until page.evaluate("location.hash.endsWith('/2')") }
    expect(page.evaluate("document.querySelector('.suada-host').shadowRoot.textContent")).to include("Final item")
    expect(page.evaluate("performance.getEntriesByType('resource').map(e => e.name).filter(n => /^(file|https?):/.test(n))")).to be_empty
  ensure
    browser&.quit
  end
end
