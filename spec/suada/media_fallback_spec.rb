# frozen_string_literal: true

require "suada/browser_output"
require "suada/emitter/static"

RSpec.describe "media alternatives" do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      @path = File.join(dir, "deck.md")
      File.write(@path, "# Demo\n")
      Dir.mkdir(File.join(dir, "part"))
      File.write(File.join(dir, "suada.yml"), "chapters: [part/demo.md]\n")
      File.write(File.join(dir, "part/demo.mp4"), "video")
      File.write(File.join(dir, "part/talk.mp3"), "audio")
      File.write(File.join(dir, "part/result.png"), "image")
      File.write(File.join(dir, "part/ja.vtt"), "WEBVTT\n\n00:00.000 --> 00:01.000\nこんにちは\n")
      example.run
    end
  end

  def compile(input)
    File.write(File.join(@dir, "part/demo.md"), "# Playback\n\n#{input}\n")
    Suada.compile(@path)
  end

  it "includes local VTT and poster assets in the viewer and embeds them in a single file" do
    deck = compile("![Look & listen](demo.mp4){captions=ja.vtt lang=ja poster=result.png}\n\n![Listen](talk.mp3){captions=ja.vtt lang=ja}")
    slide = deck.slides.last
    doc = Nokogiri::HTML5.fragment(slide.html)
    expect(doc.at_css("video")["poster"]).to end_with("result.png")
    expect(doc.css('track[kind=captions][srclang=ja]').map { |el| el["src"] }).to all(end_with("ja.vtt"))
    expect(doc.css("track").size).to eq(2)
    expect(deck.assets.size).to eq(4)
    out = File.join(@dir, "talk.html")
    Suada::Emitter::Static.single_file(deck, out)
    expect(File.read(out)).to include("data:text/vtt;base64,", "data:image/png;base64,")
    html = Suada::BrowserOutput.send(:print_html, deck, Suada::Manifest.for(deck), [[slide, slide.steps.first]], print: true, notes: false)
    page = Nokogiri::HTML5(html)
    expect(page.css("video, audio, track")).to be_empty
    expect(page.at_css("figure img")["src"]).to end_with("result.png")
    expect(page.css("figcaption").map(&:text)).to eq(["Look & listen", "Listen"])
  end

  it "shows the title of a video or an audio file as a caption" do
    doc = Nokogiri::HTML5.fragment(compile("![Look](demo.mp4 \"May & June\"){play}\n\n![Listen](talk.mp3)").slides.last.html)
    expect(doc.css(".suada-figure > video[data-play] + figcaption").map(&:text)).to eq(["May & June"])
    expect(doc.css("figcaption").size).to eq(1)
  end

  it "refuses missing, remote or invalid caption files at the media declaration" do
    File.write(File.join(@dir, "part/broken.vtt"), "unrelated file")
    %w[missing.vtt https://example.org/ja.vtt broken.vtt].each do |name|
      expect { compile("![Listen](talk.mp3){captions=#{name}}") }.to raise_error(Suada::BuildError) do |error|
        expect(error.line).to eq(3)
        expect(error.kind).to eq(name.start_with?("https:") ? :parse : :asset)
      end
    end
  end

  it "preserves the five-argument plugin API" do
    expect(Suada::Fragment::Media.new(1, "Play", "demo.mp4", "video", false).play).to be(false)
  end
end
