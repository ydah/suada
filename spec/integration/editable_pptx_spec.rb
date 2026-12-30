# frozen_string_literal: true

require "suada/cli"
require "open3"
require "tmpdir"
require "zip"

RSpec.describe "editable PowerPoint export" do
  it "limits the editable option to PowerPoint" do
    expect { expect(Suada::CLI.start(%w[export pdf --editable])).to eq(2) }.to output(/invalid option: --editable\nexport pdf does not support this option/).to_stderr
    expect { expect(Suada::CLI.start(%w[help export])).to eq(0) }.to output(/--editable/).to_stdout
  end

  it "highlights inline code without a space around it and keeps its table" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      deck = File.join(dir, "deck.md")
      File.write(deck, "# Set`name`now\n\n| A | B |\n| --- | --- |\n| `width` | 2 |\n")
      target = File.join(dir, "edit.pptx")
      expect(Suada::CLI.start(%W[export pptx --editable #{deck} -o #{target}])).to eq(0)
      slide = Zip::File.open(target) { |zip| Nokogiri::XML(zip.read("ppt/slides/slide1.xml"), &:strict) }
      expect(slide.xpath("//p:sp").map { |shape| shape.xpath(".//a:t").map(&:text).join }).to include("Setnamenow")
      expect(slide.xpath("//a:r[a:rPr/a:highlight]/a:t").map(&:text)).to contain_exactly("name", "width")
      expect(slide.xpath("//p:graphicFrame//a:tc").size).to eq(4)
    end
  end

  it "keeps list markers and lets only wrapped paragraphs wrap" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      deck = File.join(dir, "deck.md")
      File.write(deck, "---\nfooter: Internal\npage_numbers: true\nprogress: true\n---\n\n# Lists<br>and more\n\n- one **bold**\n  - nested\n\n9. nine\n10. ten\n\n#{"long words " * 30}\n\n\nH<sub>2</sub>O x<sup>3</sup>\n\n```\na\nb\n```\n")
      target = File.join(dir, "edit.pptx")
      expect(Suada::CLI.start(%W[export pptx --editable #{deck} -o #{target}])).to eq(0)
      slide = Zip::File.open(target) { |zip| Nokogiri::XML(zip.read("ppt/slides/slide1.xml"), &:strict) }
      markers = slide.xpath("//a:p").to_h do |line|
        bullet = line.at_xpath(".//a:buChar | .//a:buAutoNum")
        [line.xpath(".//a:t").map(&:text).join, bullet && (bullet["char"] || [bullet["type"], bullet["startAt"]])]
      end
      expect(markers).to include("Listsand more" => nil, "Internal" => nil, "1" => nil, "one bold" => "•", "nested" => "◦", "nine" => %w[arabicPeriod 9], "ten" => %w[arabicPeriod 9])
      colors = slide.xpath("//p:sp[.//a:buClr]").flat_map { |shape| shape.xpath(".//a:buClr/a:srgbClr/@val | .//a:r[1]/a:rPr/a:solidFill/a:srgbClr/@val").map(&:value) }
      expect(colors.uniq.size).to eq(1)
      heading, list = %w[Lists nine].map { |text| slide.at_xpath("//p:sp[.//a:t='#{text}']") }
      level = list.at_xpath(".//a:lvl1pPr")
      expect(list.at_xpath(".//a:off")["x"].to_i + level["marL"].to_i + level["indent"].to_i).to be >= heading.at_xpath(".//a:off")["x"].to_i
      wrapped = slide.xpath("//p:sp[p:txBody/a:bodyPr[not(@wrap)]]").map { |shape| shape.xpath(".//a:t").text.strip }
      expect(wrapped).to match([start_with("long words")])
      heading = slide.at_xpath("//a:p[a:r/a:t='Lists']")
      expect(heading.element_children.map { |node| node.name == "br" ? "/" : node.text }.join).to eq("Lists/and more")
      fonts = %w[nested a].to_h { |text| [text, slide.at_xpath("//a:r[a:t='#{text}']/a:rPr/a:latin")["typeface"]] }
      expect(fonts).to eq("nested" => "Arial", "a" => "Courier New")
      shifted = slide.xpath("//a:r[a:rPr/@baseline]").map { |run| [run.at_xpath("a:t").text, run.at_xpath("a:rPr")["baseline"].to_i] }
      expect(shifted).to eq([["2", -25_000], ["3", 30_000]])
      expect(slide.xpath("//p:sp[not(.//a:t)]//a:ext").map { |size| [size["cx"].to_i, size["cy"].to_i] }).to include([be_within(9525).of(12_192_000), be_within(4763).of(38_100)])
    end
  end

  it "writes a reading in brackets after its word" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      deck = File.join(dir, "deck.md")
      target = File.join(dir, "edit.pptx")
      File.write(deck, "# A\n\n短い<ruby>漢字<rt>かんじ</rt></ruby>です\n\n#{"あ" * 8}<ruby>東<rt>とう</rt>京<rt>きょう</rt></ruby>#{"い" * 200}\n続き **太字**\n")
      expect(Suada::CLI.start(%W[export pptx --editable #{deck} -o #{target}])).to eq(0)
      slide = Zip::File.open(target) { |zip| Nokogiri::XML(zip.read("ppt/slides/slide1.xml"), &:strict) }
      texts = slide.xpath("//p:sp").map { |shape| shape.xpath(".//a:t").map(&:text).join }
      expect(texts).to include("短い漢字（かんじ）です", "#{"あ" * 8}東（とう）京（きょう）#{"い" * 200}続き 太字")
      short = slide.xpath("//p:sp").find { |shape| shape.xpath(".//a:t").text.start_with?("短い") }
      expect(short.xpath(".//a:rPr/@sz").map(&:value).uniq.size).to eq(1)
      expect(short.at_xpath("p:txBody/a:bodyPr")["wrap"]).to eq("none")
    end
  end

  it "keeps faded text faded and leaves out invisible text" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      deck = File.join(dir, "deck.md")
      target = File.join(dir, "edit.pptx")
      File.write(deck, "# A\n\n```text {lines focus=2}\nfaded\nfocus\n```\n\n*gone*\n")
      Dir.mkdir(File.join(dir, "css"))
      File.write(File.join(dir, "css", "own.css"), <<~CSS)
        .suada-slide { background: white; color: black } em { opacity: 0 }
        pre { opacity: .5 } .suada-code-line[data-dim] { opacity: .4 }
        .suada-code-line::before { content: attr(data-line-number); display: inline-block; width: 3ch; text-align: right; opacity: .6 }
      CSS
      expect(Suada::CLI.start(%W[export pptx --editable #{deck} -o #{target}])).to eq(0)
      slide = Zip::File.open(target) { |zip| Nokogiri::XML(zip.read("ppt/slides/slide1.xml"), &:strict) }
      colors = slide.xpath("//a:r").to_h { |run| [run.at_xpath("a:t").text.strip, run.at_xpath("a:rPr/a:solidFill/a:srgbClr")["val"].hex & 255] }
      expect(colors.keys).to eq(%w[A faded focus 1 2])
      expect(colors).to match("A" => 0, "faded" => be_within(2).of(204), "focus" => be_within(2).of(128),
                              "1" => be_between(205, 254), "2" => be_between(129, 204))
      left = %w[1 faded].map { |text| slide.at_xpath("//p:sp[.//a:t='#{text}']//a:off")["x"].to_i }
      expect(left.first).to be < left.last
    end
  end

  it "wraps long code next to its line numbers and not below them" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      deck = File.join(dir, "deck.md")
      target = File.join(dir, "edit.pptx")
      File.write(deck, "# A\n\n```ruby {lines}\ncall(#{(1..30).map { |i| "arg#{i}" }.join(", ")})\n\nshort\n```\n")
      expect(Suada::CLI.start(%W[export pptx --editable #{deck} -o #{target}])).to eq(0)
      slide = Zip::File.open(target) { |zip| Nokogiri::XML(zip.read("ppt/slides/slide1.xml"), &:strict) }
      code, number = [/\Acall/, /\A1\z/].map { |text| slide.xpath("//p:sp").find { |shape| shape.xpath(".//a:t").map(&:text).join.match?(text) } }
      expect(code.at_xpath(".//a:bodyPr")["wrap"]).to be_nil
      left, width = code.at_xpath(".//a:off")["x"].to_i, code.at_xpath(".//a:ext[@cx]")["cx"].to_i
      expect(left).to be > number.at_xpath(".//a:off")["x"].to_i
      expect((left + width) / 9525).to be_between(1100, 1280)
      expect(code.xpath(".//a:p").map { |line| line.xpath(".//a:t").text[0, 5] }).to eq(["call(", "", "short"])
      margins = code.xpath(".//a:pPr").map { |line| [line["marL"].to_i, line["indent"].to_i] }.uniq
      expect(margins).to contain_exactly([be_between(300_000, 900_000), -margins.dig(0, 0)])
    end
  end

  it "stores a photo as JPEG unless a part of it is transparent" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    jpeg = "/9j/4AAQSkZJRgABAgAAAQABAAD/2wBDAAg+Pkk+SVVVVVVVVWRdZGhoaGRkZGRoaGhwcHCDg4NwcHBoaHBwfHyDg4+Tj4eHg4eTk5ubm7q6sr" \
             "LZ2eD/////xABLAAEBAAAAAAAAAAAAAAAAAAAABwEBAAAAAAAAAAAAAAAAAAAAABABAAAAAAAAAAAAAAAAAAAAABEBAAAAAAAAAAAAAAAAAAAA" \
             "AP/AABEIABAAEAMBIgACEQADEQD/2gAMAwEAAhEDEQA/AL+AD//Z"
    Dir.mktmpdir do |dir|
      deck = File.join(dir, "deck.md")
      target = File.join(dir, "edit.pptx")
      File.binwrite(File.join(dir, "photo.jpg"), jpeg.unpack1("m"))
      Dir.mkdir(File.join(dir, "css"))
      File.write(File.join(dir, "css", "a.css"), '[data-slide-key="round"] img { border-radius: 50% }')
      photo = "![Photo](photo.jpg){width=99.5px}"
      File.write(deck, "---\ntheme: light\n---\n# A\n\n#{photo}\n\n---\n\n<!-- {\"key\":\"round\"} -->\n# B\n\n#{photo}\n")
      expect(Suada::CLI.start(%W[export pptx --editable #{deck} -o #{target}])).to eq(0)
      Zip::File.open(target) do |zip|
        expect(zip.glob("ppt/media/*").map(&:name)).to contain_exactly("ppt/media/image1.jpeg", "ppt/media/image2.png")
        expect(zip.read("ppt/media/image1.jpeg").byteslice(0, 2)).to eq("\xFF\xD8".b)
        expect(zip.read("ppt/slides/_rels/slide1.xml.rels")).to include("image1.jpeg")
        expect(zip.read("[Content_Types].xml")).to include('Extension="jpeg" ContentType="image/jpeg"')
      end
    end
  end

  it "places images and formulas as pictures and leaves room for them in the text" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      deck = File.join(dir, "deck.md")
      target = File.join(dir, "edit.pptx")
      report = File.join(dir, "report.json")
      File.write(File.join(dir, "box.svg"), '<svg xmlns="http://www.w3.org/2000/svg" width="80" height="40"><circle cx="40" cy="20" r="20" fill="red"/></svg>')
      File.write(deck, "# A\n\nBefore $x^2$ after\n\n[![A dot](box.svg)](https://example.com)\n")
      expect(Suada::CLI.start(%W[export pptx --editable #{deck} --report #{report} -o #{target}])).to eq(0)
      expect(JSON.parse(File.read(report)).dig("pages", 0, "losses")).to eq([])
      slide, links, *images = Zip::File.open(target) do |zip|
        media = %w[image1 image1-2].map { |name| zip.read("ppt/media/#{name}.png") }
        [Nokogiri::XML(zip.read("ppt/slides/slide1.xml"), &:strict), zip.read("ppt/slides/_rels/slide1.xml.rels"), *media]
      end
      formula, dot = slide.xpath("//p:pic").to_a
      expect(dot.at_xpath(".//p:cNvPr")["descr"]).to eq("A dot")
      expect(links).to include(%(Id="#{dot.at_xpath(".//a:hlinkClick/@r:id")}"), 'Target="https://example.com"', "image1-2.png")
      expect(%w[cx cy].map { |side| dot.at_xpath(".//a:xfrm/a:ext")[side].to_i / 9525 }).to match([80, be_between(40, 41)])
      expect(images.map { |png| png.byteslice(0, 4) }).to eq(["\x89PNG".b] * 2)
      expect(images.last.byteslice(16, 10).unpack("NNCC")).to match([160, be_between(80, 82), 8, 6])
      text = slide.at_xpath("//p:sp[contains(., 'Before')]")
      expect(text.xpath(".//a:t").text).to match(/\ABefore \u00A0+ after\z/)
      left, right = [formula, text].map { |shape| shape.at_xpath(".//a:off")["x"].to_i }
      expect(left).to be > right
    end
  end

  it "keeps the line height of text with several lines" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      deck = File.join(dir, "deck.md")
      target = File.join(dir, "edit.pptx")
      File.write(deck, "# A\n\n#{"word " * 80}\n\nshort\n")
      Dir.mkdir(File.join(dir, "css"))
      File.write(File.join(dir, "css", "own.css"), "p { margin: 0; font: 20px/60px Arial }")
      expect(Suada::CLI.start(%W[export pptx --editable #{deck} -o #{target}])).to eq(0)
      slide = Zip::File.open(target) { |zip| Nokogiri::XML(zip.read("ppt/slides/slide1.xml"), &:strict) }
      long, short = slide.xpath("//p:sp[p:txBody]").to_a.last(2)
      expect([long, short].map { |shape| shape.at_xpath(".//a:lnSpc/a:spcPts/@val")&.value }).to eq(["4500", nil])
      top, single = [long, short].map { |shape| shape.at_xpath(".//a:off")["y"].to_i / 9525.0 }
      expect((single - top) % 60).to be_within(2).of((60 - 23) / 2.0)
    end
  end

  it "writes ordinary tables as PowerPoint tables" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      deck = File.join(dir, "deck.md")
      target = File.join(dir, "edit.pptx")
      report = File.join(dir, "report.json")
      File.write(deck, "# A\n\n| a | b |\n| - | -: |\n| **c** and [d](https://example.com) | |\n\nAfter\n")
      Dir.mkdir(File.join(dir, "css"))
      File.write(File.join(dir, "css", "own.css"), <<~CSS)
        table { border-collapse: collapse } td { width: 200px; height: 50px; padding: 4px 8px; background: #ddeeff }
        th { border-bottom: 2px solid #445566 }
      CSS
      expect(Suada::CLI.start(%W[export pptx --editable #{deck} --report #{report} -o #{target}])).to eq(0)
      slide = Zip::File.open(target) { |zip| Nokogiri::XML(zip.read("ppt/slides/slide1.xml"), &:strict) }
      rows = slide.xpath("//p:graphicFrame//a:tr").map { |row| row.xpath("a:tc").to_a }
      expect(rows.map { |row| row.map { |cell| cell.xpath(".//a:t").text } }).to eq([%w[a b], ["c and d", ""]])
      expect(rows.map { |row| row.last.at_xpath(".//a:pPr")["algn"] }).to eq(%w[r r])
      expect(rows.map { |row| row.first.xpath("a:tcPr/*[@w]").map { |line| [line.name, line["w"].to_i / 9525] } }).to eq([[["lnB", 2]], [["lnT", 2]]])
      expect(rows.last.first.at_xpath("a:tcPr/a:solidFill/a:srgbClr")["val"]).to eq("DDEEFF")
      expect(rows.last.first.at_xpath("a:tcPr")["marL"].to_i).to eq(8 * 9525)
      expect(rows.last.first.at_xpath(".//a:hlinkClick")).not_to be_nil
      expect(slide.xpath("//p:sp").map { |shape| shape.xpath(".//a:t").text }).to eq(%w[A After])
      expect(JSON.parse(File.read(report)).dig("pages", 0, "losses")).to eq([])
    end
  end

  it "keeps a list in one text box unless a Morph transition moves its items" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      list = "- one\n- two\n  1. deep\n  2. deeper\n- #{'long ' * 40}\n- last\n"
      File.write("#{dir}/deck.md", "# A\n\n#{list}\nAfter\n\n- other\n\n---\n\n# B\n\n- one\n- two\n\n---\n\n<!-- {\"transition\":\"morph\"} -->\n# C\n\n- one\n- two\n")
      expect(Suada::CLI.start(%W[export pptx --editable #{dir}/deck.md -o #{dir}/edit.pptx])).to eq(0)
      slides = Zip::File.open("#{dir}/edit.pptx") { |zip| (1..3).map { |i| Nokogiri::XML(zip.read("ppt/slides/slide#{i}.xml"), &:strict) } }
      boxes = slides.map { |slide| slide.xpath("//p:sp").map { |box| box.xpath(".//a:p").map { |line| line.text.strip } } }
      expect(boxes.first).to eq([["A"], ["one", "two", "deep", "deeper", ("long " * 40).strip, "last"], ["After"], ["other"]])
      expect(boxes.drop(1)).to eq([[["B"], ["one"], ["two"]], [["C"], ["one"], ["two"]]])
      expect(slides.first.xpath("//p:sp[2]//a:pPr").map { |line| line["lvl"] }).to eq(%w[0 0 1 1 0 0])
    end
  end

  it "adds no space where the text of a table cell wraps" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      cells = (8..20).map { |size| "#{'茶' * size}**太字の部分**が続く" } + (1..12).map { |size| "#{'x' * size} **bold part** and `code` ends" }
      cells << "https://example.com/a/long/address/that/breaks/at/its/slashes"
      tables = cells.each_slice(5).map { |part| "<!-- {\"layout\":\"columns\"} -->\n# A\n\n::: {slot=left}\n| a |\n| - |\n#{part.map { |cell| "| #{cell} |\n" }.join}:::\n\n::: {slot=right}\nB\n:::\n" }
      File.write("#{dir}/deck.md", tables.join("\n---\n\n"))
      expect(Suada::CLI.start(%W[export pptx --editable #{dir}/deck.md -o #{dir}/edit.pptx])).to eq(0)
      texts = Zip::File.open("#{dir}/edit.pptx") do |zip|
        tables.each_index.flat_map { |i| Nokogiri::XML(zip.read("ppt/slides/slide#{i + 1}.xml"), &:strict).xpath("//a:tc").map { |cell| cell.xpath(".//a:t").text }.drop(1) }
      end
      expect(texts).to eq(cells.map { |cell| cell.delete("*`") })
    end
  end

  it "keeps a paragraph in one text box when bold text or code starts a new line" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      texts = (28..33).map { |size| "#{'茶' * size}**太字**と`code`が続く" } + (1..6).map { |size| "#{'word ' * 13}#{'x' * size} **bold part** and `code` ends" }
      slides = texts.map.with_index { |text, i| "# A\n\n#{['', '- ', '## '][i % 3]}#{text}\n" }
      File.write("#{dir}/deck.md", "#{slides.join("\n---\n\n")}\n---\n\n# A\n\none<br>**two**\n")
      expect(Suada::CLI.start(%W[export pptx --editable #{dir}/deck.md -o #{dir}/edit.pptx])).to eq(0)
      boxes = Zip::File.open("#{dir}/edit.pptx") do |zip|
        (1..(slides.size + 1)).map { |i| Nokogiri::XML(zip.read("ppt/slides/slide#{i}.xml"), &:strict).xpath("//p:sp").map { |box| box.xpath(".//a:t").map(&:text).join } }
      end
      expect(boxes).to eq([*texts.map { |text| ["A", text.delete("*`")] }, %w[A onetwo]])
    end
  end

  it "writes only the visible text of components, each where it belongs" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      deck = File.join(dir, "deck.md")
      target = File.join(dir, "edit.pptx")
      report = File.join(dir, "report.json")
      File.write(deck, [
        "| From | To | Message |\n| - | - | - |\n| Kiosk | API | Order |".then { |table| "::: {use=sequence}\n#{table}\n:::" },
        "::: {use=array}\n- 12\n- 18\n:::",
        "::: {use=shortcuts}\n| Keys | Action |\n| - | - |\n| `B` | Blackout |\n:::\n\n::: {use=timeline}\n- **07:00** Brew\n:::",
        "::: {use=code-wall}\n```sql\nSELECT 1\n```\n\nOne query.\n:::"
      ].each_with_index.map { |body, i| "# #{i}\n\n#{body}\n" }.join("\n---\n\n"))
      expect(Suada::CLI.start(%W[export pptx --editable #{deck} --report #{report} -o #{target}])).to eq(0)
      slides = Zip::File.open(target) { |zip| (1..4).map { |n| Nokogiri::XML(zip.read("ppt/slides/slide#{n}.xml"), &:strict) } }
      texts = slides.map { |slide| slide.xpath("//p:sp[.//a:t]").map { |shape| shape.xpath(".//a:t").text.strip }.drop(1) }
      expect(texts.first(3)).to match([contain_exactly("Kiosk", "API", "Order"), contain_exactly("0", "12", "1", "18"), contain_exactly("Keys", "Action", "B", "Blackout", match(/\A07:00\u00A0{1,3} Brew\z/))])
      expect(slides[1].xpath("//p:sp[starts-with(p:nvSpPr/p:cNvPr/@name, '!!')]").map { |shape| shape.xpath(".//a:t").text }).to end_with("12", "18")
      expect(slides[2].xpath("//p:graphicFrame")).to be_empty
      expect(JSON.parse(File.read(report))["pages"].map { |page| page["losses"] }).to eq([[], [], [], ["overlapping text"]])
    end
  end

  it "writes indented code as one text box with its own lines" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      deck = File.join(dir, "deck.md")
      target = File.join(dir, "edit.pptx")
      code = "def a\n  if b\n\n    puts 1\n  end\nend"
      File.write(deck, "# A\n\n```ruby\n#{code}\n```\n\n---\n\n# B\n\n```ruby {focus=2}\n#{code}\n```\n\n---\n\n# C\n\n```\n#{code}\n```\n")
      expect(Suada::CLI.start(%W[export pptx --editable #{deck} -o #{target}])).to eq(0)
      texts = Zip::File.open(target) do |zip|
        (1..3).map do |n|
          slide = Nokogiri::XML(zip.read("ppt/slides/slide#{n}.xml"), &:strict)
          slide.xpath("//p:sp[.//a:latin/@typeface='Courier New']").map { |shape| shape.xpath(".//a:t | .//a:br").map { |node| node.name == "br" ? "\n" : node.text }.join }
        end
      end
      expect(texts).to eq([[code]] * 3)
    end
  end

  it "reports a transform only where text loses it" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      deck = File.join(dir, "deck.md")
      report = File.join(dir, "report.json")
      Dir.mkdir(File.join(dir, "css"))
      File.write(File.join(dir, "css", "own.css"), "blockquote { rotate: 3deg } em { display: inline-block; transform: scale(2) } p > strong { display: inline-block; transform: translate(9px) }")
      File.write(deck, "---\ntheme: light\n---\n" + ["::: {use=arrow variant=up}\nBack\n:::", "**Moved**", "> Turned", "*Scaled*"].each_with_index.map { |body, i| "# #{i}\n\n#{body}\n" }.join("\n---\n\n"))
      expect(Suada::CLI.start(%W[export pptx --editable --mixed #{deck} --report #{report} -o #{File.join(dir, "edit.pptx")}])).to eq(0)
      expect(JSON.parse(File.read(report))["pages"].map { |page| page.values_at("mode", "losses") }).to eq([["editable", []], ["editable", []], ["image", ["transform"]], ["image", ["transform"]]])
    end
  end

  it "keeps the signs of a comparison apart from its code" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      Dir.mkdir(File.join(dir, "layouts"))
      File.write(File.join(dir, "layouts", "pair.html"), '<section><slot name="code" accepts="code" arity="2"></slot></section>')
      deck = File.join(dir, "deck.md")
      target = File.join(dir, "edit.pptx")
      report = File.join(dir, "report.json")
      File.write(deck, "<!-- {\"key\":\"a\",\"layout\":\"pair\"} -->\n```text {compare=before}\nsame\n```\n\n```text {compare=after}\nsame\n  new\n```\n")
      expect(Suada::CLI.start(%W[export pptx --editable #{deck} --report #{report} -o #{target}])).to eq(0)
      slide = Zip::File.open(target) { |zip| Nokogiri::XML(zip.read("ppt/slides/slide1.xml"), &:strict) }
      expect(slide.xpath("//p:sp[p:txBody]").map { |shape| shape.xpath(".//a:t").map(&:text) }).to eq([["same"], ["same", "  new"], ["+"]])
      expect(JSON.parse(File.read(report)).dig("pages", 0, "losses")).to eq([])
    end
  end

  it "keeps the labels of a line chart editable and leaves out the table that the slide hides" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      deck = File.join(dir, "deck.md")
      target = File.join(dir, "edit.pptx")
      File.write(deck, "# A\n\n::: {use=line}\n| Month | Cups |\n|---|---|\n| Jan | 1 |\n| Feb | 3 |\n:::\n")
      expect(Suada::CLI.start(%W[export pptx --editable #{deck} -o #{target}])).to eq(0)
      slide = Zip::File.open(target) { |zip| Nokogiri::XML(zip.read("ppt/slides/slide1.xml"), &:strict) }
      expect(slide.xpath("//a:t").map(&:text)).to eq(%w[A 0 1 2 3 Jan Feb Cups])
      expect(%w[//a:tbl //p:cxnSp //p:pic].map { |path| slide.xpath(path).size }).to eq([0, 0, 1])
    end
  end

  it "keeps the boxes and labels of a flowchart editable" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      deck = File.join(dir, "deck.md")
      target = File.join(dir, "edit.pptx")
      File.write(deck, "# A\n\n::: {use=flowchart}\n| From | To | Label |\n|---|---|---|\n| Order | Pay | now |\n\n- Shop\n  - Pay\n:::\n")
      expect(Suada::CLI.start(%W[export pptx --editable #{deck} -o #{target}])).to eq(0)
      slide = Zip::File.open(target) { |zip| Nokogiri::XML(zip.read("ppt/slides/slide1.xml"), &:strict) }
      expect(slide.xpath("//a:t").map(&:text)).to contain_exactly("A", "Order", "Pay", "now", "Shop")
      expect(slide.xpath("//a:tbl")).to be_empty
    end
  end

  it "draws solid backgrounds and borders below the text" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      deck = File.join(dir, "deck.md")
      target = File.join(dir, "edit.pptx")
      File.write(deck, "# A\n\n> Quote\n")
      Dir.mkdir(File.join(dir, "css"))
      File.write(File.join(dir, "css", "own.css"), <<~CSS)
        h1 { border-bottom: 2px solid #445566 }
        blockquote { margin: 0; background: #ddeeff; border-left: 4px solid #112233; border-bottom: 1px solid #778899 }
      CSS
      report = File.join(dir, "report.json")
      expect(Suada::CLI.start(%W[export pptx --editable #{deck} --report #{report} -o #{target}])).to eq(0)
      slide = Zip::File.open(target) { |zip| Nokogiri::XML(zip.read("ppt/slides/slide1.xml"), &:strict) }
      fills = slide.xpath("//p:sp[not(p:txBody)]")
      expect(fills.map { |shape| shape.at_xpath(".//a:srgbClr")["val"] }).to eq(%w[445566 DDEEFF 112233])
      expect(fills[2].at_xpath(".//a:ext")["cx"].to_i).to eq(4 * 9525)
      expect(slide.xpath("//p:sp").first(3)).to eq(fills.to_a)
      line = slide.at_xpath("//p:cxnSp[following-sibling::p:sp[p:txBody]]")
      expect([line.at_xpath(".//a:ln")["w"], line.at_xpath(".//a:ext")["cy"], line.at_xpath(".//a:srgbClr")["val"]]).to eq(%w[9525 0 778899])
      ids = slide.xpath("//p:cNvPr").map { |node| node["id"] }
      expect(ids.uniq).to eq(ids)
      expect(JSON.parse(File.read(report)).dig("pages", 0, "losses")).to eq([])
      File.write(File.join(dir, "css", "own.css"), "blockquote { background: #ddeeff; border-radius: 50% } h1 { color: red }")
      expect(Suada::CLI.start(%W[export pptx --editable #{deck} --report #{report} -o #{target}])).to eq(0)
      expect(JSON.parse(File.read(report)).dig("pages", 0, "losses")).to eq([])
      xml, image = Zip::File.open(target) { |zip| [zip.read("ppt/slides/slide1.xml"), zip.read("ppt/media/image1.png")] }
      expect(xml).to include('<p:bgPr><a:blipFill><a:blip r:embed="rId2"/>', "<a:t>Quote</a:t>")
      expect(xml).not_to include('name="Fill')
      next unless system("ffmpeg", "-version", out: File::NULL, err: File::NULL)

      pixels, = Open3.capture2("ffmpeg", "-v", "error", "-i", "pipe:0", "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1", stdin_data: image, binmode: true)
      expect(pixels).to include("\xDD\xEE\xFF".b * 50)
      expect(pixels).not_to include("\xFF\x00\x00".b * 3), "the text is also in the background"
    end
  end

  it "writes measured text boxes with styled runs, persistent keys, Morph and optional notes" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      deck = File.join(dir, "deck.md")
      File.write(deck, "# [First]{k=hero}\n\nA **bold** and *italic* word. ~~Old~~ ==new== [seen]{mark=a}\n<!-- Backstage -->\n+++\n# [Second]{k=hero}\n---\n# Done\n")
      Dir.mkdir(File.join(dir, "css"))
      File.write(File.join(dir, "css", "position.css"), <<~CSS)
        .suada-slide { background-color: rgb(1, 2, 3) }
        .suada-mark { background: #ffdb71 }
        [data-k="hero"] { position: absolute; left: 120px; top: 24px; font: 40px Arial; color: #123456 }
        [data-step="2"] [data-k="hero"] { left: 320px }
      CSS
      target = File.join(dir, "edit.pptx")
      args = %W[export pptx --editable #{deck} -o #{target}]
      expect(Suada::CLI.start(args)).to eq(0)
      Zip::File.open(target) do |zip|
        expect(zip.glob("ppt/media/*")).to be_empty
        expect(zip.glob("ppt/notesSlides/*.xml")).to be_empty
        slides = zip.glob("ppt/slides/*.xml").sort_by(&:name).map { |entry| Nokogiri::XML(entry.get_input_stream.read, &:strict) }
        expect(slides.size).to eq(3)
        first, second, last = slides
        expect(first.at_xpath("//p:bg//a:srgbClr")["val"]).to eq("010203")
        heroes = [first, second].map { |slide| slide.at_xpath("//p:sp[p:nvSpPr/p:cNvPr[@name='!!hero']]") }
        expect(heroes.map { |shape| shape.xpath(".//a:t").text }).to eq(%w[First Second])
        expect(heroes.map { |shape| shape.at_xpath(".//a:off")["x"].to_i }).to eq([120, 320].map { |px| px * 9525 })
        expect(heroes.first.at_xpath(".//a:rPr")["sz"]).to eq("3000")
        expect(heroes.first.at_xpath(".//a:rPr/a:solidFill/a:srgbClr")["val"]).to eq("123456")
        expect(first.xpath("//a:r[a:rPr[@b='1']]/a:t").map(&:text)).to include("bold")
        expect(first.xpath("//a:r[a:rPr[@i='1']]/a:t").map(&:text)).to include("italic")
        expect(first.xpath("//a:t").map(&:text).join).to include("A bold and italic word.")
        expect(first.xpath("//a:r[a:rPr[@strike='sngStrike']]/a:t").map(&:text)).to eq(["Old"])
        expect(first.xpath("//a:r[a:rPr/a:highlight/a:srgbClr[@val='FFFF00']]/a:t").map(&:text)).to eq(["new"])
        expect(first.xpath("//a:r[a:rPr/a:highlight/a:srgbClr[@val='FFDB71']]/a:t").map(&:text)).to eq(["seen"])
        expect(second.at_xpath("//mc:Choice/p:transition/p159:morph", second.collect_namespaces)["option"]).to eq("byObject")
        expect([first, last]).to all(satisfy { |slide| slide.xpath("//*[local-name()='morph']").empty? })
      end
      expect(Suada::CLI.start(args + %w[--steps last --notes])).to eq(0)
      Zip::File.open(target) do |zip|
        expect(zip.comment).to eq(Suada::Manifest::PRIVATE_NOTES_MARKER)
        expect(zip.glob("ppt/slides/*.xml").size).to eq(2)
        expect(zip.read("ppt/notesSlides/notesSlide1.xml")).to include("Backstage")
      end
    end
  end
end
