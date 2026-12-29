# frozen_string_literal: true

require "suada/cli"
require "io/wait"
require "socket"
require "tmpdir"
require "zip"

RSpec.describe "document exports" do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      @deck = File.join(dir, "deck.md")
      File.write(@deck, "---\nnotes: step\n---\n# First\n<!-- Always private -->\n+++\n# Second\n<!-- Step two only -->\n---\n# Final\n")
      example.run
    end
  end

  it "rejects notes for a public raster export" do
    expect { expect(Suada::CLI.start(%W[export png #{@deck} --notes -o #{@dir}/img])).to eq(2) }
      .to output(/--notes/).to_stderr
  end

  it "preserves deck input when an output path points to the source" do
    original = File.read(@deck)
    expect { expect(Suada::CLI.start(%W[export pdf #{@deck} -o #{@deck}])).to eq(2) }
      .to output(/input/).to_stderr
    expect(File.read(@deck)).to eq(original)
  end

  it "keeps every step of a tree traversal in the reader" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      steps = (1..6).map { |active| "::: {use=traversal active=#{active}}\n- Sum\n  - Left\n  - Right\n:::\n" }
      File.write(path, "# Walk\n\n#{steps.join("\n+++ {carry}\n\n")}")
      steps = Nokogiri::HTML5(Suada::Emitter::Static.reader(Suada.compile(path))).css("article")
      expect(steps.map { |step| step.css("[aria-current], .suada-action").map { |node| node.text.strip } }).to eq(
        [%w[Sum enter], %w[Left enter], %w[Left leave], %w[Right enter], %w[Right leave], %w[Sum leave]]
      )
    end
  end

  it "labels the pages of a Japanese deck in Japanese and leaves the slide text alone" do
    File.write(@deck, "---\nlang: ja-JP\ntitle: Read\nnotes: step\n---\n# Search\n<!-- 補足 -->\n+++ {carry}\nClose\n\n---\n\n# 本文\n")
    deck = Suada.compile(@deck)
    single = File.join(@dir, "one.html")
    Suada::Emitter::Static.single_file(deck, single, reader: true)
    pages = [Suada::Emitter::Static.index(deck, reader: true), Suada::Emitter::Static.reader(deck), Suada::Emitter::Static.outline(deck),
             Suada::Emitter::Static.handout(deck, thumbnails: %w[a.png b.png], notes: true), File.read(single)].map { |html| Nokogiri::HTML5(html) }
    names = pages.map { |page| page.css("nav a, nav button, dialog button, label, section > aside h3, [popovertarget]").map { |node| node["aria-label"] || node.text.strip } + page.css("[title], [aria-label]").flat_map { |node| [node["title"], node["aria-label"]].compact } }
    expect(names.flatten.grep(/[a-z]{2}/)).to be_empty
    expect(names.first).to include("読む", "全文", "スライド一覧", "次のスライド", "閉じる")
    expect(pages.map { |page| page.at_css("h1")&.text }).to eq([nil, "読む · Read", "全文 · Read", "配布資料 · Read", nil])
    expect(pages[2].css("h2, h3, p").map(&:text)).to include("Search", "ステップ 2", "Close")
  end

  it "describes drawings and numbers in text without the slide styles" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, <<~MD)
        # Order

        ::: {use=arrow variant=down}
        Return
        :::

        ::: {use=array}
        - 3
        - 7
        :::

        ::: {use=sequence}
        | From | To | Message |
        | --- | --- | --- |
        | Kiosk | API | Order |
        :::
      MD
      deck = Suada.compile(path)
      [Suada::Emitter::Static.outline(deck), Suada::Emitter::Static.reader(deck)].each do |html|
        main = Nokogiri::HTML5(html).at_css("section")
        expect(main.at_css("svg")).to be_nil
        expect(main.xpath(".//text()").map(&:text).join(" ").split).to eq(["Order", "Down", "arrow", "Return", "0:", "3", "1:", "7", "From", "To", "Message", "Kiosk", "API", "Order"])
      end
    end
  end

  it "generates tagged, bookmarked PDF and inserts only requested note pages" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    File.write(@deck, File.read(@deck).sub("# First", '<!-- {"section":"Opening","time":"1m"} -->' + "\n# First"))
    path = File.join(@dir, "talk.pdf")
    args = %W[export pdf #{@deck} --steps all -o #{path}]
    expect(Suada::CLI.start(args)).to eq(0)
    pdf = File.binread(path)
    expect(pdf).to include("/Outlines", "/StructTreeRoot")
    expect(pdf.scan(%r{/Type\s*/Page\b}).size).to eq(3)
    expect(pdf).to include("/Title (Opening)", "/Title (First)", "/Title (Final)")
    text_available = system("pdftotext", "-v", out: File::NULL, err: File::NULL)
    expect(Open3.capture2("pdftotext", path, "-").first).not_to include("Always private") if text_available
    tagged, status = Open3.capture2e("pdfinfo", "-struct-text", path) if text_available
    expect(tagged.scan('"First"').size).to eq(1) if status&.success?
    expect(Suada::CLI.start(args + ["--notes"])).to eq(0)
    expect(Open3.capture2("pdftotext", path, "-").first).to include("Always private", "Step two only") if text_available
    expect(File.binread(path).scan(%r{/Type\s*/Page\b}).size).to eq(5)
  end

  it "keeps only the colored parts of code in the outline" do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "deck.md"), "# A\n\n```ruby\ndef a = b(1, \"<x>\") # c\n```\n")
      deck = Suada.compile(File.join(dir, "deck.md"))
      slide, outline = [deck.slides.first.html, Suada::Emitter::Static.outline(deck)].map { |html| Nokogiri::HTML5.fragment(html).at_css("code") }
      expect(outline.text).to eq(slide.text)
      kinds = outline.css("span[class]").map { |part| part["class"] }.uniq
      expect(kinds).to include("k", "mi", "c1")
      kinds.each { |kind| expect(Suada::Emitter::Static::EMPHASIS).to match(/\.#{kind}\b/) }
      expect(slide.css("span[class]").size).to be > outline.css("span[class]").size
    end
  end

  it "shows the table of each flowchart in the outline and not its drawing" do
    Dir.mktmpdir do |dir|
      chart = "::: {use=flowchart}\n| From | To |\n|---|---|\n| %s | **B** |\n| **B** | C |\n:::\n"
      File.write(File.join(dir, "deck.md"), "# A\n\n#{format(chart, 'One')}\n#{format(chart, 'Two')}\nLast\n")
      outline = Nokogiri::HTML5(Suada::Emitter::Static.outline(Suada.compile(File.join(dir, "deck.md"))))
      expect(outline.css("section td").map(&:text)).to eq(%w[One B B C Two B B C])
      expect(outline.at_css("section").text).to include("Last")
      expect(outline.at_css(".suada-flow, .suada-box, svg")).to be_nil
    end
  end

  context "with links between slides" do
    before do
      File.write(@deck, <<~MARKDOWN)
        <!-- {"key":"intro"} -->
        # Intro

        [Final](#final), [first](#middle/1), [answer](#middle/@answer) and [Suada](https://example.com/?a=1&b=2)

        ---

        <!-- {"key":"middle"} -->
        # Middle

        +++ {carry name=answer}

        Answer

        ---

        <!-- {"key":"final"} -->
        # Final

        [Back](#intro)
      MARKDOWN
    end

    it "sends each link to the frame that shows its step" do
      deck = Suada.compile(@deck)
      frames = ->(steps) { Suada::BrowserOutput.selected_steps(deck, steps) }
      expect(Suada::Emitter::Static.destinations(deck, frames["all"])).to eq("intro" => 0, "middle/1" => 1, "middle/@answer" => 2, "final" => 3)
      expect(Suada::Emitter::Static.destinations(deck, frames["last"])).to eq("intro" => 0, "middle/1" => 1, "middle/@answer" => 1, "final" => 2)
      outline = Nokogiri::HTML5(Suada::Emitter::Static.outline(deck))
      expect(outline.css('a[href^="#"]').map { |link| outline.at_xpath("//*[@id='#{link["href"].delete_prefix("#")}']")&.next_element&.text }).to eq(["Final", "Middle", "Step 2", "Intro"])
    end

    it "keeps them in the PDF, even on a page without an outline entry" do
      skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
      path = File.join(@dir, "talk.pdf")
      expect(Suada::CLI.start(%W[export pdf #{@deck} --steps all -o #{path}])).to eq(0)
      pdf = File.binread(path)
      pages = pdf.scan(%r{(\d+) 0 obj\s*<<\s*/Type\s*/Page\b}).flatten
      destinations = pdf.scan(%r{/([^\s/\[]+)\s*\[(\d+) 0 R\s*/XYZ}).to_h { |name, page| [name.gsub("#2F", "/"), pages.index(page)] }
      expect(destinations).to include("intro" => 0, "middle/1" => 1, "middle/@answer" => 2, "final" => 3)
      expect(File.stat(path).mode & 0o777).to eq(0o666 & ~File.umask)
    end

    it "keeps them in PowerPoint, on the text itself when that is editable" do
      skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
      { [] => "//p:cNvPr/a:hlinkClick", ["--editable"] => "//a:rPr/a:hlinkClick" }.each do |options, query|
        path = File.join(@dir, "talk.pptx")
        expect(Suada::CLI.start(%W[export pptx #{@deck} -o #{path}] + options)).to eq(0)
        links = Zip::File.open(path) do |zip|
          [1, 4].map do |n|
            targets = Nokogiri::XML(zip.read("ppt/slides/_rels/slide#{n}.xml.rels")).css("Relationship").to_h { |row| [row["Id"], [row["Target"], row["TargetMode"]]] }
            Nokogiri::XML(zip.read("ppt/slides/slide#{n}.xml"), &:strict).xpath(query).map { |link| [*targets.fetch(link["r:id"]), link["action"]] }
          end
        end
        jump = "ppaction://hlinksldjump"
        expect(links).to eq([[["slide4.xml", nil, jump], ["slide2.xml", nil, jump], ["slide3.xml", nil, jump], ["https://example.com/?a=1&b=2", "External", nil]], [["slide1.xml", nil, jump]]])
      end
    end
  end

  it "renders every requested step at canvas size as PNG and WebP" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    %w[png webp].each do |format|
      dir = File.join(@dir, format)
      expect(Suada::CLI.start(%W[export #{format} #{@deck} --steps all -o #{dir}])).to eq(0)
      files = Dir.glob(File.join(dir, "*.#{format}"))
      expect(files.size).to eq(3)
      expect(files.map { |file| File.binread(file) }.uniq.size).to eq(3)
      if format == "png"
        expect(File.binread(files.first)[16, 8].unpack("NN")).to eq([1280, 720])
        other = File.join(dir, "other.png")
        File.write(other, "keep")
        expect(Suada::CLI.start(%W[export png #{@deck} -o #{dir}])).to eq(0)
        expect(Dir.glob(File.join(dir, "slide-*.png"))).to eq(files.drop(1))
        expect(File.read(other)).to eq("keep")
      else
        expect(File.binread(files.first)[8, 4]).to eq("WEBP")
      end
    end
  end

  it "exports only the slides selected by key, number or range" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    File.write(@deck, %w[One Two Three Four Five].map { |title| "# #{title}\n\n+++ {carry}\n\nMore\n" }.join("\n---\n\n"))
    dir = File.join(@dir, "images")
    expect { expect(Suada::CLI.start(%W[export png #{@deck} --slides five,2-3 -o #{dir}/])).to eq(0) }.to output("exported 3 slides → #{dir}/\n").to_stdout
    expect(Dir.children(dir).grep(/png\z/).sort).to eq(%w[slide-002-step-002.png slide-003-step-002.png slide-005-step-002.png])
    report = File.join(@dir, "report.json")
    expect(Suada::CLI.start(%W[export pptx #{@deck} --slides 4,five --editable --report #{report} -o #{File.join(@dir, "talk.pptx")}])).to eq(0)
    expect(JSON.parse(File.read(report)).fetch("pages").map { |page| page.values_at("key", "step") }).to eq([["four", 1], ["four", 2], ["five", 1], ["five", 2]])
  end

  it "prefers an exact slide key and rejects a selection that matches nothing" do
    File.write(@deck, "<!-- {\"key\":\"2-3\"} -->\n# A\n\n---\n\n# Intro\n\n---\n\n# C\n")
    deck = Suada.compile(@deck)
    expect(deck.pick(%w[2-3]).slides.map(&:number)).to eq([1])
    expect(deck.pick(%w[3 1 1-2]).slides.map(&:number)).to eq([1, 2, 3])
    expect { deck.pick(%w[1 inrto]) }.to raise_error(Suada::UsageError, "no slide matches 'inrto'\ndid you mean 'intro'?")
    %w[4 3-2 0].each { |item| expect { deck.pick([item]) }.to raise_error(Suada::UsageError, /no slide matches/) }
  end

  it "launches Chrome for the cover again only after the first slide or stylesheet changes" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    allow(Suada::BrowserOutput).to receive(:launch_browser).and_call_original
    covers = ["# One\n\n---\n\n# Two", "# One\n\n---\n\n# Changed", "# Changed\n\n---\n\n# Two"].map do |text|
      File.write(@deck, text)
      Suada.build(@deck, out: File.join(@dir, "web"))
      File.binread(File.join(@dir, "web", "og.png"))
    end
    expect(covers[1]).to eq(covers[0])
    expect(covers[2]).not_to eq(covers[0])
    expect(Suada::BrowserOutput).to have_received(:launch_browser).twice
  end

  it "reuses the cover of an earlier process unless the file was changed" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    allow(Suada::BrowserOutput).to receive(:launch_browser).and_call_original
    cover = File.join(@dir, "web", "og.png")
    build = lambda do
      Suada::BrowserOutput.instance_variable_set(:@cover, nil)
      Suada.build(@deck, out: File.join(@dir, "web"))
      File.binread(cover)
    end
    first = build.call
    allow(Suada::BrowserOutput).to receive(:require).and_call_original
    allow(Suada::BrowserOutput).to receive(:require).with("ferrum").and_raise(LoadError)
    expect(build.call).to eq(first)
    expect(Suada::BrowserOutput).to have_received(:launch_browser).once
    allow(Suada::BrowserOutput).to receive(:require).with("ferrum").and_call_original
    File.binwrite(cover, first.dup.tap { |png| png.setbyte(60, png.getbyte(60) ^ 1) })
    expect(build.call).to eq(first)
    expect(Suada::BrowserOutput).to have_received(:launch_browser).twice
  end

  it "keeps rendered Web, PDF, and PNG pixels within the rasterizer tolerance" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    skip "requires Poppler and FFmpeg" unless %w[pdftoppm ffmpeg].all? { |tool| system(tool, "-version", out: File::NULL, err: File::NULL) || system(tool, "-v", out: File::NULL, err: File::NULL) }

    File.write(@deck, "---\nprogress: true\n---\n\n# Pixel parity\n\nVisible body text\n")
    Dir.mkdir(File.join(@dir, "css"))
    File.write(File.join(@dir, "css", "parity.css"), ".suada-slide { background: #359a65 } .slot-title { background: #fbde76 }")
    deck = Suada.compile(@deck)
    web = File.join(@dir, "web.png")
    Suada::BrowserOutput.with_page(deck, @deck, "last") do |page, width, height|
      page.go_to(page.evaluate("new URL('index.html', location.href).href"))
      Timeout.timeout(5) { sleep 0.02 until page.evaluate("!!document.querySelector('.suada-host')?.shadowRoot.querySelector('.slot-title')") }
      page.evaluate("document.querySelector('nav').remove(); document.fonts.ready.then(() => true)")
      page.screenshot(path: web, area: { x: 0, y: 0, width:, height: })
    end
    pdf = File.join(@dir, "talk.pdf")
    Suada::BrowserOutput.pdf(deck, @deck, pdf)
    dir = File.join(@dir, "images")
    Suada::BrowserOutput.images(deck, @deck, dir, steps: "last", format: "png")
    expect(system("pdftoppm", "-singlefile", "-r", "96", "-png", pdf, File.join(@dir, "page"))).to be(true)
    web_rgb = rgb(web)
    line, above = [2, 20].map { |rows| web_rgb.bytesize - (1280 * 3 * rows) + (640 * 3) }
    [Dir.glob(File.join(dir, "*.png")).fetch(0), File.join(@dir, "page.png")].each do |file|
      actual = rgb(file)
      expect(actual.bytesize).to eq(web_rgb.bytesize)
      expect(actual.byteslice(line, 3).bytes).to match(web_rgb.byteslice(line, 3).bytes.map { |value| be_within(24).of(value) })
      expect((actual.getbyte(above + 1) - actual.getbyte(line + 1)).abs).to be > 24
      different = 0
      (0...actual.bytesize).step(3) do |pixel|
        different += 1 if (0..2).any? { |ch| (actual.getbyte(pixel + ch) - web_rgb.getbyte(pixel + ch)).abs > 24 }
      end
      expect(different.to_f / (actual.bytesize / 3)).to be < 0.02
    end
  end

  it "keeps the proportions of an image that sets one dimension and does not fit" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    File.write(File.join(@dir, "photo.svg"), '<svg xmlns="http://www.w3.org/2000/svg" width="1600" height="1200"><rect width="1600" height="1200"/></svg>')
    File.write(File.join(@dir, "box.svg"), '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 30"><rect width="40" height="30"/></svg>')
    sizes = ["width=100%", "height=100%", "width=300px height=300px", "width=100% fit=fill"]
    File.write(@deck, "---\ntheme: light\n---\n#{sizes.map { |size| "# Photo\n\n![A](photo.svg){#{size}}\n" }.join("\n---\n\n")}\n---\n\n# Box\n\nText\n\n![A](box.svg)\n")
    ratios = Suada::BrowserOutput.with_page(Suada.compile(@deck), @deck, "last") do |page, *|
      page.evaluate(<<~JS)
        [...document.querySelectorAll(".suada-page img")].map(image => {
          const {width, height} = image.getBoundingClientRect();
          return getComputedStyle(image).objectFit === "contain" ? image.naturalWidth / image.naturalHeight : width / height;
        })
      JS
    end
    expect(ratios.first(3)).to match([be_within(0.01).of(4.0 / 3), be_within(0.01).of(4.0 / 3), 1])
    expect(ratios[3]).to be > 2
    expect(ratios.last).to be_within(0.01).of(4.0 / 3)
  end

  it "shrinks the pictures that a slide compares to the height of the slide" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    File.write(File.join(@dir, "tall.svg"), '<svg xmlns="http://www.w3.org/2000/svg" width="900" height="1600"><rect width="900" height="1600"/></svg>')
    File.write(@deck, "---\ntheme: light\n---\n# Screens\n\n::: {use=compare}\n## Before\n\n![Old](tall.svg)\n\n## After\n\n![New](tall.svg)\n:::\n")
    boxes = Suada::BrowserOutput.with_page(Suada.compile(@deck), @deck, "last") do |page, *|
      page.evaluate("[...document.querySelectorAll('.suada-page img')].map(image => image.getBoundingClientRect()).map(({top, bottom, width, height}) => [top, bottom, width / height])")
    end
    expect(boxes.size).to eq(2)
    expect(boxes).to all(match([be > 200, be_between(600, 657), be_within(0.01).of(9.0 / 16)]))
  end

  it "keeps linked and captioned pictures on the slide in every built-in layout" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    File.write(File.join(@dir, "tall.svg"), '<svg xmlns="http://www.w3.org/2000/svg" width="900" height="1600"><rect width="900" height="1600"/></svg>')
    links = ['[![A](tall.svg)](https://example.com)', '[![A](tall.svg)](https://example.com){width=1500px}',
             '![A](tall.svg "Source: survey")', '[![A](tall.svg "Source: survey")](https://example.com){width=100%}']
    slides = links.flat_map do |link|
      ["# Default\n\n#{link}\n", "# Compare\n\n::: {use=compare}\n## A\n\n#{link}\n\n## B\n\nText\n:::\n",
       "<!-- {\"layout\":\"columns\"} -->\n# Columns\n\n::: {slot=left}\n#{link}\n:::\n\n::: {slot=right}\nText\n:::\n"]
    end
    File.write(@deck, "---\ntheme: light\n---\n#{slides.join("\n---\n\n")}")
    boxes = Suada::BrowserOutput.with_page(Suada.compile(@deck), @deck, "last") do |page, *|
      page.evaluate(<<~JS)
        [...document.querySelectorAll(".suada-page > .suada-slide")].map(slide => {
          const frame = slide.getBoundingClientRect(), box = slide.querySelector("img").getBoundingClientRect();
          const bottom = (slide.querySelector("figcaption") ?? slide.querySelector("img")).getBoundingClientRect().bottom;
          return [box.right - frame.left, bottom - frame.top, box.height];
        })
      JS
    end
    expect(boxes.size).to eq(12)
    expect(boxes).to all(match([be <= 1201, be <= 657, be > 300]))
  end

  it "uses the portrait canvas in the Web viewer and the exported PDF" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    File.write(@deck, "---\naspect_ratio: '9:16'\n---\n# Portrait example\n\nRead this slide vertically.\n")
    deck = Suada.compile(@deck)
    Suada::BrowserOutput.with_page(deck, @deck, "last") do |page, width, height|
      page.go_to(page.evaluate("new URL('index.html', location.href).href"))
      Timeout.timeout(5) { sleep 0.02 until page.evaluate("!!document.querySelector('.suada-host')?.shadowRoot.querySelector('.slot-title')") }
      geometry = page.evaluate(<<~JS)
        (() => {
          const section = document.querySelector('.suada-host').shadowRoot.querySelector('section');
          const {width, height} = section.getBoundingClientRect();
          return width / height;
        })()
      JS
      expect([width, height]).to eq([720, 1280])
      expect(geometry).to be_within(0.001).of(9.0 / 16)
    end
    path = File.join(@dir, "portrait.pdf")
    expect(Suada::CLI.start(%W[export pdf #{@deck} -o #{path}])).to eq(0)
    dimensions = File.binread(path).match(%r{/MediaBox\s*\[0\s+0\s+([\d.]+)\s+([\d.]+)\s*\]}).captures.map(&:to_f)
    expect(dimensions[0]).to be_within(1).of(540)
    expect(dimensions[1]).to be_within(1).of(960)
  end

  it "generates the cover and PDF without requesting CSS resources from another origin" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    TCPServer.open("127.0.0.1", 0) do |other|
      Dir.mkdir(File.join(@dir, "css"))
      File.write(File.join(@dir, "css/test.css"),
                 ".suada-slide {background-image: url(http://127.0.0.1:#{other.local_address.ip_port}/tile.png)}")
      dist = File.join(@dir, "web")
      Suada.build(@deck, out: dist)
      expect(File.binread(File.join(dist, "og.png"), 8)).to eq("\x89PNG\r\n\x1a\n".b)
      path = File.join(@dir, "talk.pdf")
      expect(Suada::CLI.start(%W[export pdf #{@deck} -o #{path}])).to eq(0)
      expect(other.wait_readable(0)).to be_nil
    end
  end

  def rgb(file)
    bytes, status = Open3.capture2("ffmpeg", "-v", "error", "-i", file, "-frames:v", "1", "-pix_fmt", "rgb24", "-f", "rawvideo", "-", binmode: true)
    expect(status).to be_success
    bytes
  end

  it "prints the handout with final-step thumbnails and optional notes" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    path = File.join(@dir, "handout.pdf")
    expect(Suada::CLI.start(%W[export handout #{@deck} --notes -o #{path}])).to eq(0)
    expect(File.binread(path)).to include("%PDF", "/Subtype /Image")
  end

  it "captures images at a multiple of the canvas size" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    require "zip"
    size = ->(png) { png.byteslice(16, 8).unpack("NN") }
    images, pptx = %w[images talk.pptx].map { |name| File.join(@dir, name) }
    expect(Suada::CLI.start(%W[export png #{@deck} --slides 1 --scale 3 -o #{images}])).to eq(0)
    expect(Dir.glob("#{images}/*.png").map { |file| size.call(File.binread(file)) }).to eq([[3840, 2160]])
    expect { expect(Suada::CLI.start(%W[export pptx #{@deck} --slides 1 --scale 2 -o #{pptx}])).to eq(0) }.to output("exported 1 slide → #{pptx}\n").to_stdout
    Zip::File.open(pptx) do |archive|
      expect(size.call(archive.read("ppt/media/image1.png"))).to eq([2560, 1440])
      expect(archive.read("ppt/presentation.xml")).to include(%(<p:sldSz cx="#{1280 * 9525}" cy="#{720 * 9525}"/>))
    end
  end

  it "divides the PowerPoint slides into the sections of the deck" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    require "zip"
    pptx = File.join(@dir, "talk.pptx")
    sections = lambda do |*options|
      expect(Suada::CLI.start(["export", "pptx", @deck, *options, "-o", pptx])).to eq(0)
      xml = Nokogiri::XML(Zip::File.open(pptx) { |archive| archive.read("ppt/presentation.xml") }).remove_namespaces!
      expect(xml.xpath("//section/@id").map(&:value).uniq.size).to eq(xml.xpath("//section").size)
      xml.xpath("//section").map { |section| [section["name"], section.xpath(".//sldId/@id").map { |id| id.value.to_i - 255 }] }
    end
    expect(sections.call).to be_empty
    File.write(@deck, "<!-- {\"section\":\"Q&A <1>\"} -->\n# A\n\n+++ {carry}\n\nMore\n\n---\n\n# B\n\n---\n\n<!-- {\"section\":\"End\"} -->\n# C\n")
    expect(sections.call).to eq([["Q&A <1>", [1, 2, 3]], ["End", [4]]])
    expect(sections.call("--slides", "2-3")).to eq([["Q&A <1>", [1]], ["End", [2]]])
  end

  it "rejects a scale that the canvas or format cannot use" do
    { %w[png --scale 0] => /between 1 and 12/, %w[webp --scale 13] => /between 1 and 12/, %w[pptx --editable --scale 2] => /requires --mixed/ }.each do |options, message|
      expect { expect(Suada::CLI.start(["export", *options, @deck, "-o", File.join(@dir, "out")])).to eq(2) }.to output(message).to_stderr
    end
  end

  it "packages each step as a PowerPoint slide and keeps optional notes on their proper steps" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    require "zip"
    path = File.join(@dir, "talk.pptx")
    args = %W[export pptx #{@deck} -o #{path}]
    expect(Suada::CLI.start(args)).to eq(0)
    Zip::File.open(path) do |archive|
      expect(archive.glob("ppt/media/*.png").size).to eq(3)
      expect(archive.glob("ppt/notesSlides/*.xml")).to be_empty
      title = Nokogiri::XML(archive.read("docProps/core.xml")).at_xpath("//*[local-name()='title']").text
      expect(title).to eq(Suada.compile(@deck).title).and match(/\S/)
      expect(archive.entries.none?(&:zip64?)).to be(true)
    end
    expect(Suada::CLI.start(args + ["--notes"])).to eq(0)
    Zip::File.open(path) do |archive|
      rels = archive.entries.select { |entry| entry.name.end_with?(".rels") }
      expect(archive.entries.none?(&:zip64?)).to be(true)
      expect(rels.map(&:name)).to include("_rels/.rels", "ppt/_rels/presentation.xml.rels")
      expect(archive.read("ppt/slideMasters/_rels/slideMaster1.xml.rels")).to include('../theme/theme1.xml')
      expect(archive.read("ppt/notesMasters/_rels/notesMaster1.xml.rels")).to include('../theme/theme2.xml')
      rels.each do |entry|
        folder = File.dirname(File.dirname(entry.name))
        xml = Nokogiri::XML(entry.get_input_stream.read) { |config| config.strict.nonet }
        xml.xpath("//*[local-name()='Relationship']/@Target").each do |target|
          part = Pathname(File.join(folder, target.value)).cleanpath.to_s
          expect(archive.find_entry(part)).not_to be_nil, "#{entry.name} points to missing #{part}"
        end
      end
      expect(archive.glob("ppt/slides/slide*.xml").size).to eq(3)
      notes = archive.glob("ppt/notesSlides/notesSlide*.xml").sort_by(&:name)
      expect(notes.map { |n| Nokogiri::XML(n.get_input_stream.read).xpath("//*[local-name()='t']").map(&:text) })
        .to eq([["Always private"], ["Always private", "Step two only"], []])
    end
  end
end
