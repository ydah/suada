# frozen_string_literal: true

require "suada/cli"
require "suada/mcp"
require "suada/stage_session"
require "suada/video_export"

RSpec.describe "Delivering a technical talk" do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      FileUtils.cp_r(File.expand_path("../../lib/suada/examples", __dir__) + "/.", dir)
      @path = File.join(dir, "deck.md")
      @deck = Suada.compile(@path, edition: "web")
      example.run
    end
  end

  it "generates a deterministic trace and retrieves public content without local author data" do
    old = File.read("#{@dir}/parse.md")
    expect(Suada::CLI.start(%W[trace #{@dir}/expr.json --key parse -o #{@dir}/parse.md])).to eq(0)
    expect(File.read("#{@dir}/parse.md")).to eq(old)
    expect(@deck.step_names.dig("parse", "shift-plus")).to eq(4)
    mcp = Suada::MCP.new(@dir)
    args = { "path" => "deck.md", "edition" => "web" }
    reply = mcp.send(:invoke, "public_outline", args)
    text = reply.dig(:content, 0, :text)
    expect(JSON.parse(text).map { |row| row["key"] }).to eq(%w[intro parse close])
    expect(text).not_to include("まず会場")
    expect(text).not_to include(@dir)
    expect(mcp.send(:invoke, "public_outline", args.merge("edition" => "stage"))).to include(isError: true)
    change = mcp.send(:invoke, "compare_steps", args.merge("left" => "parse/3", "right" => "parse/@shift-plus"))
    expect(change.dig(:content, 0, :text)).to include("op", "shift")
  end

  it "records the public rendering itself when private slides changed the stage page numbers" do
    session = Suada::StageSession.new(@deck, record_run: true)
    expect(session.snapshot.fetch("titles").keys).to eq(%w[intro parse close])
    expect { Suada::StageSession.new(@deck, route: "main") }.to raise_error(Suada::UsageError, /stage/)
  end

  it "measures changed pixels only inside the requested public frames" do
    skip "set SUADA_BROWSER_TEST=1" unless ENV["SUADA_BROWSER_TEST"] == "1"
    mcp = Suada::MCP.new(@dir)
    args = { "path" => "deck.md", "edition" => "web", "left" => "parse/3", "right" => "parse/@shift-plus", "visual" => true }
    result = mcp.send(:invoke, "compare_steps", args)
    expect(JSON.parse(result.dig(:content, 0, :text)).fetch("changedPixels")).to be_positive
    expect(result.to_s).not_to include(@dir)
    expect(mcp.send(:invoke, "compare_steps", args.merge("edition" => "stage"))).to include(isError: true)
  end

  it "compares selected text, links and assets before handing off a bundle" do
    expect { expect(Suada::CLI.start(%W[compare #{@path} --left stage --right web])).to eq(0) }.to output(/"removed".*walk/m).to_stdout
    expect(Suada::CLI.start(%W[export bundle #{@path} --edition web -o #{@dir}/delivery --formats html])).to eq(0)
    expect(Dir.children("#{@dir}/delivery")).to contain_exactly("talk.html", "contents.json")
    expect(File.read("#{@dir}/delivery/talk.html")).not_to include("まず会場")
    expect { expect(Suada::CLI.start(%W[export bundle #{@path} --edition web -o #{@dir}/delivery --formats html,pdf])).to eq(2) }.to output(/existing/).to_stderr
    expect(Dir.children("#{@dir}/delivery")).to contain_exactly("talk.html", "contents.json")
  end

  it "rounds cumulative boundaries, preserves reverse visits and refuses excluded material" do
    id = "a" * 32
    root = File.join(@dir, ".suada", "runs", id)
    FileUtils.mkdir_p(root)
    steps = @deck.slides.to_h { |s| [s.key, s.steps.map { |step| Digest::SHA256.hexdigest(step.html) }] }
    File.write("#{root}/meta.json", JSON.generate(version: "suada.run/1", sessionId: id, renderingDigest: @deck.rendering_digest, steps:, ended: true))
    events = %w[start move move blackout stop].map.with_index do |kind, i|
      JSON.generate(seq: i + 1, kind:, key: "parse", step: [3, 4, 3, 3, 3][i], atMs: i * 333, blackout: i >= 3)
    end
    File.write("#{root}/events.jsonl", events.join("\n"))
    [24, 30, 60].each do |fps|
      spans = Suada::VideoExport.visits(@deck, id, fps)
      expect(spans.sum(&:frames)).to eq((1332 * fps / 1000.0).round)
      expect(spans.map(&:direction)).to eq([0, 1, -1, 0])
      expect(spans.last.blackout).to be(true)
    end
    File.write("#{@dir}/css/another.css", ".talk {color: white}")
    expect { Suada::VideoExport.visits(Suada.compile(@path, edition: "web"), id, 30) }.to raise_error(Suada::BuildError, /render/)
    File.write("#{root}/events.jsonl", events.join("\n").sub("parse", "detail"))
    expect { Suada::VideoExport.visits(@deck, id, 30) }.to raise_error(Suada::BuildError, /detail/)
  end

  it "exits successfully on warning-only preflight" do
    warning = Suada::BuildError.new(kind: :lint, severity: "warning", message: "manual check", help: "inspect")
    allow(Suada::Preflight).to receive(:run).and_return([warning])
    expect { expect(Suada::CLI.start(%W[preflight #{@path} --format json --edition web])).to eq(0) }.to output(/warning/).to_stderr
  end
end

RSpec.describe "Sharing and static export" do
  it "uses the edition cover and canonical links under a subpath" do
    Dir.mktmpdir do |dir|
      deck = Suada.compile(File.expand_path("../../lib/suada/examples/deck.md", __dir__), edition: "web")
      Suada::Emitter::Distribution.write(deck, out: dir, reader: true, cover: false, base_url: "https://example.com/talk/")
      expect(File.read("#{dir}/read.html")).to include("https://example.com/talk/index.html#parse/@shift-plus")
      expect(File.read("#{dir}/index.html")).to include('property="og:url" content="https://example.com/talk/"')
      expect { Suada::Emitter::Static.index(deck, base_url: "javascript:alert(1)") }.to raise_error(Suada::UsageError)
    end
  end

  it "keeps boxes, line numbers, arrows and callouts next to editable text" do
    skip "set SUADA_BROWSER_TEST=1" unless ENV["SUADA_BROWSER_TEST"] == "1"
    Dir.mktmpdir do |dir|
      slides = ["Text with ==marks== and [more]{mark=a}\n\n> Quote\n\n- Item", "> [!NOTE]\n> Box", "```ruby {lines}\nx = 1\n```",
                "::: {use=pipeline active=2}\n- One\n- Two\n:::", "[Target]{k=t}\n\n::: {call=t}\nCallout\n:::"]
      File.write("#{dir}/deck.md", slides.map { |body| "# A\n\n#{body}\n" }.join("\n---\n\n"))
      expect(Suada::CLI.start(%W[export pptx #{dir}/deck.md --editable --mixed --report #{dir}/loss.json -o #{dir}/a.pptx])).to eq(0)
      pages = JSON.parse(File.read("#{dir}/loss.json"))["pages"]
      expect(pages.map { |page| page["losses"] }).to eq([[]] * 5)
      expect(pages.map { |page| page["mode"] }).to eq(["editable"] * 5)
      require "zip"
      Zip::File.open("#{dir}/a.pptx") do |zip|
        backgrounds = (1..5).map { |n| zip.read("ppt/slides/slide#{n}.xml")[%r{<p:bgPr><a:(\w+)}, 1] }
        expect(backgrounds).to eq(%w[solidFill solidFill solidFill blipFill blipFill])
        expect(zip.read("ppt/slides/slide4.xml")).to include("<a:t>One</a:t>")
      end
    end
  end

  it "reports editable losses and converts just the affected page to a picture" do
    skip "set SUADA_BROWSER_TEST=1" unless ENV["SUADA_BROWSER_TEST"] == "1"
    require "zip"
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p("#{dir}/css")
      File.write("#{dir}/css/own.css", "blockquote { transform: rotate(2deg) }")
      File.write("#{dir}/deck.md", "# One\n\n---\n\n# Two\n\n> Tilted\n\n---\n\n# Three\n")
      expect(Suada::CLI.start(%W[export pptx #{dir}/deck.md --editable --mixed --report #{dir}/loss.json -o #{dir}/a.pptx])).to eq(0)
      expect(JSON.parse(File.read("#{dir}/loss.json"))["pages"][1]).to include("key" => "two", "losses" => ["transform"])
      Zip::File.open("#{dir}/a.pptx") do |zip|
        expect(zip.read("ppt/slides/slide1.xml")).to include("One")
        expect(zip.read("ppt/slides/slide2.xml")).to include("<p:pic>")
        expect(zip.read("ppt/slides/slide2.xml")).not_to include("<a:t>")
        expect(zip.read("ppt/slides/slide3.xml")).not_to include("morph")
      end
    end
  end
end

RSpec.describe "Recorded video" do
  it "synchronizes explicit captions only, rejects overlaps and exports visit chapters" do
    Dir.mktmpdir do |dir|
      deck = Suada.compile(File.expand_path("../../lib/suada/examples/deck.md", __dir__), edition: "web")
      visits = [Suada::VideoExport::Visit.new(0, 1, 10, 0, false), Suada::VideoExport::Visit.new(1, 4, 20, 1, false)]
      path = File.join(dir, "cues.json")
      cue = { startMs: 30, endMs: 400, text: "A & B" }
      File.write(path, JSON.generate([cue, cue]))
      expect { Suada::VideoTracks.new(deck, visits, 30, captions: path) }.to raise_error(Suada::UsageError, /overlap/)
      File.write(path, JSON.generate([cue]))
      tracks = Suada::VideoTracks.new(deck, visits, 30, captions: path)
      expect(tracks.captions).to include("00:00:00.030 --> 00:00:00.400", "A &amp; B")
      expect(tracks.chapters).to include("00:00:00.333 --> 00:00:01.000", "1 + 2")
      expect(tracks.chapters).not_to include("まず会場")
    end
  end

  it "encodes exact visit lengths, blackout, audio and subtitle files" do
    skip "set SUADA_BROWSER_TEST=1" unless ENV["SUADA_BROWSER_TEST"] == "1"
    Dir.mktmpdir do |dir|
      skip "install ffmpeg and ffprobe" unless %w[ffmpeg ffprobe].all? { |bin| system(bin, "-version", out: File::NULL, err: File::NULL) }
      path = File.join(dir, "deck.md")
      File.write(path, "---\ncanvas: 320x180\n---\n<!-- {\"key\":\"a\"} -->\n# Hello\n")
      deck = Suada.compile(path)
      id = "b" * 32
      root = File.join(dir, ".suada", "runs", id)
      FileUtils.mkdir_p(root)
      digest = Digest::SHA256.hexdigest(deck.slides[0].steps[0].html)
      File.write("#{root}/meta.json", JSON.generate(version: "suada.run/1", sessionId: id, renderingDigest: deck.rendering_digest, steps: { a: [digest] }, ended: true))
      events = %w[start blackout stop].map.with_index { |kind, i| JSON.generate(seq: i + 1, kind:, key: "a", step: 1, atMs: i * 500, blackout: i >= 1) }
      File.write("#{root}/events.jsonl", events.join("\n"))
      expect(system("ffmpeg", "-v", "error", "-f", "lavfi", "-i", "sine=duration=1", "#{dir}/a.wav")).to be(true)
      File.write("#{dir}/cues.json", '[{"startMs":0,"endMs":500,"text":"Hello"}]')
      output = "#{dir}/result.mp4"
      expect(Suada::CLI.start(%W[export video #{path} --run #{id} --fps 6 --audio #{dir}/a.wav --captions #{dir}/cues.json --chapters -o #{output}])).to eq(0)
      info, status = Open3.capture2("ffprobe", "-v", "error", "-show_streams", "-of", "json", output)
      expect(status).to be_success
      streams = JSON.parse(info).fetch("streams")
      expect(streams.map { |stream| stream["codec_type"] }).to eq(%w[video audio])
      expect(streams.first["nb_frames"]).to eq("6")
      expect(File.read("#{dir}/result.vtt")).to include("Hello")
      expect(File.read("#{dir}/result.chapters.vtt")).to include("Hello")
    end
  end
end
