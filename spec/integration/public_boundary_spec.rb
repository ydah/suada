# frozen_string_literal: true

require "open3"
require "tmpdir"
require "suada/cli"

RSpec.describe "Public edition distribution boundary" do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      @deck = File.join(dir, "deck.md")
      @dist = File.join(dir, "dist")
      File.write(File.join(dir, "suada.yml"), <<~YAML)
        editions:
          stage: {purpose: stage, include: [example, backstage, diagram]}
          web: {purpose: public, include: [example, diagram]}
      YAML
      File.write(@deck, <<~MD)
        ---
        notes: step
        ---
        <!-- {"key":"example","first_step":"start"} -->
        # PublicExample

        ```text {src=local-example.txt range=2}
        ```

        <!-- 内緒 -->

        +++ {carry name=detail}

        PublicDetail

        <!-- 極秘 -->

        ---

        <!-- {"key":"backstage"} -->
        # PrivateExample

        ![PrivateDiagram](staff.svg)

        ---

        <!-- {"key":"diagram"} -->
        # PublicDiagram

        ![Green rectangle](audience.svg)
      MD
      File.write(File.join(dir, "local-example.txt"), "BeforeExcerpt\nPublicExcerpt\nAfterExcerpt\n")
      File.write(File.join(dir, "staff.svg"), rectangle("PrivateAsset", "#f93716"))
      @image = rectangle("PublicAsset", "#31ef75")
      File.write(File.join(dir, "audience.svg"), @image)
      example.run
    end
  end

  def rectangle(title, color)
    %(<svg xmlns="http://www.w3.org/2000/svg" width="160" height="80"><title>#{title}</title><rect width="160" height="80" fill="#{color}"/></svg>)
  end

  def check_public(bytes, location)
    forbidden = %w[内緒 極秘 backstage PrivateExample PrivateDiagram PrivateAsset staff.svg local-example.txt BeforeExcerpt AfterExcerpt]
    forbidden.concat([@dir, "suada.origins/1", Suada::Manifest::PRIVATE_NOTES_MARKER])
    forbidden.each do |term|
      expect(bytes.b).not_to include(term.b), "#{location} contains #{term.inspect}"
    end
  end

  def check_manifest(manifest)
    expect(manifest.fetch("slideCount")).to eq(2)
    expect(manifest.fetch("slides").map { |s| s.values_at("key", "steps", "hasNotes") })
      .to eq([["example", 2, false], ["diagram", 1, false]])
  end

  it "credits only selected assets and omits local paths from delivery metadata" do
    File.write("#{@dir}/credits.json", JSON.generate("staff.svg" => "Private credit", "audience.svg" => "CC BY 4.0, Artist"))
    args = %W[export bundle #{@deck} --edition web --formats html --licenses #{@dir}/credits.json -o #{@dist}]
    expect(Suada::CLI.start(args)).to eq(0)
    json = File.read("#{@dist}/contents.json")
    expect(json).not_to include("Private credit")
    expect(json).not_to include(@dir)
    metadata = JSON.parse(json)
    expect(metadata.fetch("licenses").values).to eq(["CC BY 4.0, Artist"])
    expect(metadata.fetch("fonts")).not_to be_empty
  end

  it "ships only the selected text and image in both the directory and the embedded payload" do
    stage = Suada.compile(@deck, edition: "stage")
    expect(stage.slides.first.speaker_notes.map(&:text)).to eq(%w[内緒 極秘])
    expect(stage.slides.map(&:key)).to eq(%w[example backstage diagram])
    Suada::Emitter::Distribution.write(stage, out: @dist, reader: true, cover: false)
    expect(Dir.children("#{@dist}/assets")).to include(a_string_ending_with("-staff.svg"))
    expect(File.read("#{@dist}/read.html")).to include("PrivateExample")

    deck = Suada.compile(@deck, edition: "web")
    Suada::Emitter::Distribution.write(deck, out: @dist, reader: true, record: true, cover: false)
    check_manifest(JSON.parse(File.read("#{@dist}/manifest.json")))
    expect(Dir.children("#{@dist}/slides").size).to eq(2)
    expect(Dir.children("#{@dist}/assets")).to contain_exactly(a_string_ending_with("-audience.svg"))
    expect(File.read(Dir.glob("#{@dist}/assets/*").fetch(0))).to eq(@image)
    expect(File.read("#{@dist}/read.html")).to include("PublicExcerpt", "PublicDetail", "PublicDiagram")
    Dir.glob("**/*", File::FNM_DOTMATCH, base: @dist).each do |name|
      path = File.join(@dist, name)
      next if File.directory?(path)
      check_public(name, "file name")
      check_public(File.binread(path), name)
    end

    single = File.join(@dir, "talk.html")
    args = %W[build #{@deck} --edition web --reader --single-file #{single} --manifest-version 3]
    expect { expect(Suada::CLI.start(args)).to eq(0) }.to output(/built 2 slides/).to_stdout
    html = File.read(single)
    check_public(html, "single-file HTML")
    payload = JSON.parse(Nokogiri::HTML5(html).at_css("#suada-deck").text)
    check_manifest(payload)
    check_public(JSON.generate(payload), "embedded JSON")
    expect(payload.fetch("slides").first.fetch("html")).to include("PublicExcerpt", "PublicDetail")
    expect(payload.fetch("assets").values).to eq(["data:image/svg+xml;base64,#{[@image].pack('m0')}"])
  end

  it "refuses a same-size edit containing a two-character speaker note before running the publish command" do
    deck = Suada.compile(@deck, edition: "web")
    Suada::Emitter::Distribution.write(deck, out: @dist, reader: true, record: true, cover: false)
    reader = File.join(@dist, "read.html")
    before = File.read(reader)
    after = before.sub("PublicDetail", "Public内緒")
    expect(after.bytesize).to eq(before.bytesize)
    expect(after).to include("内緒")
    File.write(reader, after)
    marker = File.join(@dir, "invoked")
    args = ["publish", @deck, "--edition", "web", "--dir", @dist, "--format", "json", "--", RbConfig.ruby, "-e", "File.write(ARGV.fetch(0), 'ran')", marker]
    expect { expect(Suada::CLI.start(args)).to eq(1) }.to output(/SU0903.*read\.html/m).to_stderr
    expect(File).not_to exist(marker)
  end

  it "exports only the three audience steps to PDF, PNG and a mixed editable PowerPoint archive" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    require "zip"
    pdf = File.join(@dir, "talk.pdf")
    png = File.join(@dir, "png")
    pptx = File.join(@dir, "talk.pptx")
    args = [@deck, "--edition", "web", "--steps", "all"]
    expect(Suada::CLI.start(["export", "pdf", *args, "-o", pdf])).to eq(0)
    bytes = File.binread(pdf)
    expect(bytes.scan(%r{/Type\s*/Page\b}).size).to eq(3)
    check_public(bytes, "PDF metadata")
    if system("pdftotext", "-v", out: File::NULL, err: File::NULL)
      text, status = Open3.capture2("pdftotext", pdf, "-")
      expect(status).to be_success
      check_public(text, "PDF text")
      pages = text.split("\f")
      expect(pages.size).to eq(3)
      expect(pages[0]).to include("PublicExcerpt")
      expect(pages[1]).to include("PublicDetail", "PublicExcerpt")
      expect(pages[2]).to include("PublicDiagram")
    end

    expect(Suada::CLI.start(["export", "png", *args, "-o", png])).to eq(0)
    images = Dir.glob("#{png}/*.png").map { |path| File.binread(path) }
    expect(images.size).to eq(3)
    expect(images.uniq.size).to eq(3)
    check_diagram = lambda do |image|
      next unless system("ffmpeg", "-version", out: File::NULL, err: File::NULL)

      rgb, status = Open3.capture2("ffmpeg", "-v", "error", "-i", "pipe:0", "-pix_fmt", "rgb24", "-f", "rawvideo", "pipe:1",
                                  stdin_data: image, binmode: true)
      expect(status).to be_success
      expect(rgb).to include("\x31\xef\x75".b * 30), "missing green audience diagram"
      expect(rgb).not_to include("\xf9\x37\x16".b * 30), "found red staff diagram"
    end
    check_diagram.call(images.last)
    expect(Suada::CLI.start(["export", "pptx", *args, "--editable", "--mixed", "-o", pptx])).to eq(0)
    Zip::File.open(pptx) do |archive|
      expect(archive.glob("ppt/slides/slide*.xml").size).to eq(3)
      expect(archive.glob("ppt/notes*/*")).to be_empty
      archive.entries.each do |entry|
        check_public(entry.name, "archive entry")
        check_public(archive.read(entry.name), entry.name)
      end
      expect(archive.read("ppt/slides/slide1.xml")).to include("PublicExcerpt")
      expect(archive.read("ppt/slides/slide2.xml")).to include("PublicExcerpt", "PublicDetail")
      expect(archive.read("ppt/slides/slide3.xml")).to include("PublicDiagram", "<p:pic>")
      expect(archive.glob("ppt/media/*.png").map(&:name)).to eq(["ppt/media/image3.png"])
      check_diagram.call(archive.read("ppt/media/image3.png"))
    end
  end
end
