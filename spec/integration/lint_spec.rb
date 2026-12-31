# frozen_string_literal: true

require "tmpdir"
require "zip"
require "suada/cli"
require "suada/lint"

RSpec.describe Suada::Lint do
  it "warns about links that depend on the position of a slide" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, "# はじめに\n\n[a](#slide-2) [b](#slide-3) [c](#plan) [d](#slide-5) [e](#slide-2/1)\n\n---\n\n# 詳細\n\n---\n\n# Slide 3\n\n---\n\n<!-- {\"key\":\"plan\"} -->\n# 計画\n\n---\n\n<!-- {\"key\":\"slide-5\"} -->\n# 最後\n")
      errors = []
      Suada::CompilationContext.broken_links(Suada::Pipeline::Session.new(path).compile) { |error| errors << error }
      expect(errors).to contain_exactly(*[an_object_having_attributes(code: "SU0820", severity: "warning", line: 3, message: /\A#slide-2 names another slide/, help: /"key":"plan"/)] * 2)
    end
  end

  it "warns about links to files next to the deck, which are not published" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      ["資料 1.pdf", "~a"].each { |name| File.write(File.join(dir, name), "x") }
      File.write(path, "# A\n\n[a](https://example.com/deck.md) [b](mailto:a@example.com) [c](../deck.md) [d](/deck.md) [e](other/) [f](missing.pdf) [g](a%00b) [h](~b) [i](?deck.md)\n\n---\n\n# B\n\n[j](<資料 1.pdf#page=2>)\n\n<!-- step -->\n\n[k](~a)\n")
      errors = Suada::CompilationContext.enum_for(:broken_links, Suada::Pipeline::Session.new(path).compile).to_a
      expect(errors.map { |error| [error.code, error.severity, error.slide_number || error.slide_key, error.message[/'(.*)'/, 1]] }.uniq).to eq([["SU0815", "warning", "b", "資料 1.pdf"], ["SU0815", "warning", "b", "~a"]])
      expect(errors.first).to have_attributes(line: 9, help: %r{https://example.com/資料 1.pdf\z})
    end
  end

  it "reports each image file over 2 MB once, where it first appears" do
    Dir.mktmpdir do |dir|
      { "big one.svg" => 2_100_000, "wall.svg" => 3_000_000, "small.svg" => 1_900_000 }.each do |name, size|
        File.write(File.join(dir, name), %(<svg xmlns="http://www.w3.org/2000/svg" width="9" height="9"><desc>#{name}#{' ' * size}</desc></svg>))
      end
      path = File.join(dir, "deck.md")
      File.write(path, <<~MD)
        # Small

        ![Small](small.svg)

        ---

        <!-- {"key":"late"} -->
        # Late

        +++ {carry}

        ![Big](<big one.svg>)

        ---

        <!-- {"key":"wall","background":"wall.svg"} -->
        # Wall

        ![Big again](<big one.svg>)
      MD
      rows = described_class.source_rows(Suada.compile(path))
      expect(rows.map { |row| row.values_at("rule", "message", "key", "step", "line") })
        .to contain_exactly(["heavy-image", "big one.svg is 2.1 MB", "late", 2, 12], ["heavy-image", "wall.svg is 3.0 MB", "wall", 1, 19])
    end
  end

  it "checks computed text, image descriptions, and configurable severities in Chrome" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, "# Presentation\n\nSmall text with a [link](#presentaton) and [another](#presentation)\n\n![](image.svg)\n")
      File.write(File.join(dir, "image.svg"), '<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"></svg>')
      File.write(File.join(dir, "suada.yml"), "lint:\n  missing-alt: error\n  contrast: off\n")
      Dir.mkdir(File.join(dir, "css"))
      File.write(File.join(dir, "css", "custom.css"), ".suada-slide {background: #aaa; color: #bbb; font-size: 16px}")
      deck = Suada::Pipeline::Session.new(path, preview: true).compile
      reports = described_class.run(deck, path)
      findings = reports.to_h { |report| [report.code, report.severity] }

      expect(findings).to include("SU0802" => "warning", "SU0804" => "error")
      expect(findings).not_to have_key("SU0803")
      expect(reports.select { |report| report.code == "SU0815" }).to contain_exactly(
        an_object_having_attributes(severity: "warning", line: 3, slide_number: 1, message: "unknown destination #presentaton", help: /\Adid you mean 'presentation'\?/)
      )
    end
  end

  it "fits a large image below the text in every built-in theme" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(File.join(dir, "image.svg"), '<svg xmlns="http://www.w3.org/2000/svg" width="6000" height="4000"></svg>')
      File.write(File.join(dir, "wide.svg"), '<svg xmlns="http://www.w3.org/2000/svg" width="100%" viewBox="0 0 60 40"></svg>')
      File.write(File.join(dir, "tall.svg"), '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 80"></svg>')
      %w[light dark talk].each do |theme|
        File.write(path, "---\ntheme: #{theme}\n---\n# Alone\n\n![Large](image.svg)\n\n---\n\n# With text\n\nBody\n\n![Large](image.svg)\n\n" \
                         "---\n\n# Text below\n\n![Large](image.svg)\n\n::: {slot=below}\nBelow\n:::\n\n---\n\n# Without a size\n\nBody\n\n![Wide](wide.svg)\n\n---\n\n# Tall\n\n![Tall](tall.svg)\n\n" \
                         "---\n\n<!-- {\"layout\":\"stack\"} -->\n# In turn\n\nOne\n\n![Large](image.svg \"Source\")\n\nTwo\n\n![Tall](tall.svg)\n\nThree\n")
        reports = described_class.run(Suada::Pipeline::Session.new(path, preview: true).compile, path)
        expect(reports.map(&:message)).to eq([]), theme
      end
    end
  end

  it "measures the contrast of text on marks and code plates" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      code = "```ruby {glyphs k=c mark-a='1 + 2'}\nx = 1 + 2 # note\nputs \"hello\"\n```"
      markdown = "# Marks\n\nA [marked]{mark=a} and [another]{mark=b} word\n\n---\n\n# Code\n\n#{code}\n"
      run = -> { described_class.run(Suada::Pipeline::Session.new(path, preview: true).compile, path).map { |report| [report.slide_number, report.message] } }
      %w[light dark talk].each do |theme|
        File.write(path, "---\ntheme: #{theme}\n---\n#{markdown}")
        expect(run.call).to eq([]), theme
      end
      FileUtils.mkdir(File.join(dir, "css"))
      File.write(File.join(dir, "css", "custom.css"), ".suada-mark { background: #ffdb71 } .suada-plate { background: #ebeef0 }")
      File.write(path, "---\ntheme: dark\n---\n#{markdown}")
      expect(run.call).to contain_exactly([1, "text contrast is 1.23:1"], [2, /\Atext contrast is 1\./])
    end
  end

  it "counts about as many words in Japanese as in the same text in English" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      japanese = "- 今期の売上は1,234,567円で、前年より12.5％増えました\n- 問い合わせの対応時間を平均45分から20分に短縮することを目標にします\n"
      english = "- Sales this term were 1,234,567 yen, up 12.5% from last year\n- We aim to cut the average response time to inquiries from 45 to 20 minutes\n"
      counts = [japanese, english].map do |text|
        File.write(path, "# A\n\n#{text * 4}")
        Suada::Lint.run(Suada.compile(path), path).filter_map { |finding| finding.message[/\Astep contains (\d+) words/, 1]&.to_i }.first
      end
      expect(counts).to all(be > 80)
      expect(counts.first.fdiv(counts.last)).to be_between(0.8, 1.1)
    end
  end

  it "measures the contrast of text on a background photo" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      # The slide shows only the middle of this tall picture: white on the left, black on the right, and no red.
      File.write(File.join(dir, "photo.svg"), <<~SVG)
        <svg xmlns="http://www.w3.org/2000/svg" width="800" height="1600">
          <rect width="800" height="1600" fill="red"/><rect y="500" width="400" height="600" fill="white"/><rect x="400" y="500" width="400" height="600"/>
        </svg>
      SVG
      slide = "# Title\n\n::: {slot=left}\nLeft\n:::\n\n::: {slot=right}\nRight and [marked]{mark=a}\n:::\n"
      run = lambda do |settings, theme|
        File.write(path, "---\ntheme: #{theme}\n---\n<!-- {\"layout\":\"columns\",\"background\":\"photo.svg\"#{settings}} -->\n#{slide}")
        described_class.run(Suada::Pipeline::Session.new(path, preview: true).compile, path).map { |report| [report.line, report.message[/\Atext contrast is 1\.\d+:1 on part of the photo/]] }
      end
      expect(run.call("", "light")).to match([[12, a_string_starting_with("text")]])
      expect(run.call("", "dark")).to match([[5, a_string_starting_with("text")]])
      expect(run.call(',"dim":true', "light")).to eq([])
    end
  end

  it "counts the words that a line chart shows and not those of its hidden table" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, "# Title\n\n::: {use=line}\n| Day | Cups |\n|---|---|\n#{(1..60).map { |day| "| #{day} | #{day} |\n" }.join}:::\n")
      expect(described_class.run(Suada::Pipeline::Session.new(path, preview: true).compile, path).map(&:message)).to eq([])
    end
  end

  it "finds no overflow in a line chart with long labels at both ends and shows fewer labels in a column" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      chart = lambda do |labels|
        "::: {use=line}\n| Q | A | B |\n|---|---|---|\n#{labels.each_with_index.map { |text, i| "| #{text} | #{i} | #{i + 0.1} |\n" }.join}:::\n"
      end
      months = chart.call((1..12).map { |month| "#{month}月" })
      File.write(path, "# Long\n\n#{chart.call(['September in the year 2025', 'October', 'November in the year 2026'])}\n---\n\n# Wide\n\n#{months}\n---\n\n" \
                       "<!-- {\"layout\":\"columns\"} -->\n# Column\n\n::: {slot=left}\n#{months}:::\n\n::: {slot=right}\nText\n:::\n")
      expect(described_class.run(Suada::Pipeline::Session.new(path, preview: true).compile, path).map(&:message)).to eq([])
      target = File.join(dir, "edit.pptx")
      expect(Suada::CLI.start(%W[export pptx --editable #{path} -o #{target}])).to eq(0)
      shown = [2, 3].map do |slide|
        Zip::File.open(target) { |zip| Nokogiri::XML(zip.read("ppt/slides/slide#{slide}.xml")) }.xpath("//a:t").count { |node| node.text.end_with?("月") }
      end
      expect(shown).to eq([12, 4])
    end
  end

  it "shrinks a line chart to the height left below the title and the text in every built-in theme" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      chart = "::: {use=line}\n| Week | Before | After |\n| - | - | - |\n| 1 | 412 | 409 |\n| 2 | 405 | 402 |\n| 3 | 420 | 419 |\n:::\n"
      title = "# A title that is long enough to need a second line on the slide"
      slides = ["#{title}\n\n#{chart}", "# Text\n\nAbove\n\n#{chart}", "<!-- {\"layout\":\"columns\"} -->\n#{title}\n\n::: {slot=left}\n#{chart}:::\n\n::: {slot=right}\nText\n:::\n"]
      found = %w[light dark talk].map do |theme|
        File.write(path, "---\ntheme: #{theme}\nfooter: Example\n---\n#{slides.join("\n---\n\n")}")
        described_class.run(Suada::Pipeline::Session.new(path, preview: true).compile, path).map { |report| [report.slide_number, report.message] }
      end
      expect(found).to eq([[], [], []])
      File.write(path, "---\ntheme: talk\n---\n#{title}\n\nAbove\n\n#{chart}\nBelow\n")
      messages = described_class.run(Suada::Pipeline::Session.new(path, preview: true).compile, path).map(&:message)
      expect(messages).to include("text leaves too little height for the chart")
    end
  end

  it "accepts a flowchart in either direction and counts its words once" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      rows = "| From | To | Label |\n|---|---|---|\n| Order received | Payment | |\n| Payment | Brew the coffee | accepted |\n| Payment | Order received | declined |\n" \
             "| Brew the coffee | Counter | here |\n| Brew the coffee | Rider | to go |\n| Order received | Rider | express |\n"
      File.write(path, ["", " variant=down"].map { |variant| "# Title\n\n::: {use=flowchart active=Payment#{variant}}\n#{rows}:::\n" }.join("\n---\n\n"))
      expect(described_class.run(Suada::Pipeline::Session.new(path, preview: true).compile, path).map(&:message)).to eq([])
    end
  end

  it "fits long code on a slide with a smaller font_size" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      code = (1..17).map { |n| "value_#{n} = #{n}\n" }.join
      rules = %w[light talk].product(["{}", '{"font_size":22}']).map do |theme, settings|
        File.write(path, "---\ntheme: #{theme}\n---\n<!-- #{settings} -->\n# Title\n\n```ruby\n#{code}```\n")
        described_class.run(Suada::Pipeline::Session.new(path, preview: true).compile, path).map(&:code).include?("SU0801")
      end
      expect(rules).to eq([true, false, true, false])
    end
  end

  it "keeps links and code readable on a slide with a color of medium brightness" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      slides = %w[#b85042 #028090 #00a896 #ff9900].map do |color|
        %(<!-- {"background":"#{color}"} -->\n# Title\n\n[Link](https://example.org) and `code`\n\n```ruby {lines}\n# Note\ndef a = "text" * 2\n```\n)
      end
      table = "| Part | Meaning |\n|---|---|\n| GET | Method |\n| /orders | Path |"
      ["{use=metric}\n84%\n\nof orders", "{use=anatomy active=2}\n#{table}"].each { |text| slides << %(<!-- {"background":"#ff9900"} -->\n# Title\n\n::: #{text}\n:::\n) }
      %w[light dark].each do |theme|
        File.write(path, "---\ntheme: #{theme}\n---\n#{slides.join("\n---\n\n")}")
        expect(described_class.run(Suada::Pipeline::Session.new(path, preview: true).compile, path).map(&:message)).to eq([])
      end
    end
  end

  it "keeps highlighted component text readable and does not misjudge text on filled shapes" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      samples = File.read("docs/standard-components.md").scan(/^(`{3,})markdown\n(.*?)^\1$/m).map(&:last).grep(/active=/)
      samples << "# Shape\n\n::: {use=shape style=solid}\nReady\n:::\n"
      expect(samples.size).to be > 5
      %w[light dark].each do |theme|
        File.write(path, "---\ntheme: #{theme}\n---\n#{samples.join("\n---\n\n")}")
        reports = described_class.run(Suada::Pipeline::Session.new(path, preview: true).compile, path)
        expect(reports.select { |report| report.code == "SU0803" }.map { |report| [report.slide_key, report.message] }).to eq([]), theme
      end
    end
  end

  it "fits structures and the stopwatch into a side column in every built-in theme" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      parts = { "map" => "| Drink | Price |\n| --- | --- |\n| Latte | €4 |\n| Mocha | €5 |", "linked-list" => "- A\n- B\n- C", "stopwatch" => "" }
      slides = parts.map { |name, body| %(<!-- {"layout":"columns"} -->\n# A\n\n::: {slot=left}\n::: {use=#{name}}\n#{body}\n:::\n:::\n\n::: {slot=right}\nText\n:::\n) }
      %w[light talk].each do |theme|
        File.write(path, "---\ntheme: #{theme}\n---\n#{slides.join("\n---\n\n")}")
        Suada::BrowserOutput.with_page(Suada::Pipeline::Session.new(path, preview: true).compile, path, "last") do |browser, _, _|
          sizes = browser.evaluate(<<~JS)
            () => Array.from(document.querySelectorAll(".suada-page"), page => {
              const range = document.createRange(), side = page.querySelector(".slot-left").getBoundingClientRect();
              const parts = [...page.querySelectorAll(".suada-map td, .suada-linked-list li, .suada-stopwatch button")];
              range.selectNodeContents(parts[0]);
              return [parts.every(part => part.getBoundingClientRect().right <= side.right + 1),
                new Set(Array.from(range.getClientRects(), line => Math.round(line.top))).size,
                page.querySelector("li") ? new Set(parts.map(part => part.offsetTop)).size : 1];
            })
          JS
          expect(sizes).to eq([[true, 1, 1]] * 3), theme
        end
      end
    end
  end

  it "wraps a long address and reports a formula that covers the other side of a comparison" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      sum = 16.times.map { |i| "x_{#{i}}" }.join(" + ")
      File.write(path, <<~MARKDOWN)
        # Address

        See https://example.com/#{'averylongsegment' * 8} now

        ---

        # Compare

        ::: {use=compare}
        ## A

        $$
        #{sum}
        $$

        ## B

        Text
        :::
      MARKDOWN
      reports = described_class.run(Suada::Pipeline::Session.new(path, preview: true).compile, path)
      expect(reports.map { |report| [report.slide_key, report.message] }).to match([["compare", /\Athe left side covers the right side by \d{3}px\z/]])

      three = { left: "a", middle: "$$\n#{[*'a'..'v'].join('+')}\n$$", right: "b" }.map { |name, body| "::: {slot=#{name}}\n#{body}\n:::\n" }
      File.write(path, %(---\ntheme: light\n---\n<!-- {"layout":"columns"} -->\n# Three\n\n#{three.join("\n")}))
      reports = described_class.run(Suada::Pipeline::Session.new(path, preview: true).compile, path)
      expect(reports.map(&:message)).to match([/\Athe middle side covers the right side by \d{3}px\z/])
    end
  end

  it "reports table cells and footnotes that Markdown leaves out" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, <<~'MARKDOWN')
        # Table

        | Op | Meaning |
        |---|---|
        | `a || b` | either |
        | `a \| b` | pipe |
        | short |

        > | x |
        > |---|
        > | 1 | 2 |

        Text[^used]

        [^used]: Shown
        [^gone]: Lost

        ```text
        [^code]: not a footnote
        [code]: words
        ```

        [注]: 予算は税抜きです

        [Price]:
        Free

        [//]: # (comment)
        [site]: https://example.com
        [page]: guide.html
        [used]: Words
        [used]

        Text
        [shown]: Words

        \\[escaped]: Words

        ![A](a.svg "Shown") ![B](a.svg "Shown")

        Text ![A](a.svg "Lost")

        - ![A](a.svg "Item")
      MARKDOWN
      File.write(File.join(dir, "a.svg"), '<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40"></svg>')
      rows = described_class.source_rows(Suada.compile(path))
      expect(rows.select { |row| row["rule"] == "lost-text" }.map { |row| row.values_at("rule", "line", "message") }).to eq([
        ["lost-text", 5, "the table does not show 'b` | either'"], ["lost-text", 11, "the table does not show '2'"],
        ["lost-text", 41, "an image inside text does not show its caption 'Lost'"], ["lost-text", 43, "an image inside text does not show its caption 'Item'"],
        ["lost-text", 16, "no text refers to footnote 'gone', so it does not appear"],
        ["lost-text", 23, "Markdown reads '[注]: 予算は税抜きです' as a link definition, so it does not appear"],
        ["lost-text", 25, "Markdown reads '[Price]: Free' as a link definition, so it does not appear"]
      ])
    end
  end

  it "finds visible notes and markup of other tools without a browser" do
    Dir.mktmpdir do |dir|
      path, part = File.join(dir, "talk.md"), File.join(dir, "part.md")
      File.write(path, "# A {.center}\n\n`--`\n\n+++ {carry}\n\n![B](my chart.png)\n")
      File.write(File.join(dir, "suada.yml"), "chapters:\n  - part.md\n")
      File.write(part, "# C\n\nNote: secret\n\n> Note: quoted\n\n- Note: listed\n\n  ::: {use=bars}\n\nUse `[^1]` and {braces} -- here\n\n<!-- Note: hidden -->\n")
      rows = described_class.static(Suada.compile(path)).map { |row| [row.code, File.basename(row.file), row.line, row.step_number, row.message] }
      expect(rows).to eq([
        ["SU0819", "talk.md", 1, 1, "the audience can see '{.center}'"], ["SU0819", "talk.md", 7, 2, "the audience can see '![B](my chart.png)'"],
        ["SU0816", "part.md", 3, 1, "the audience can see the text after 'Note:'"],
        ["SU0819", "part.md", 9, 1, "the audience can see '::: {use=bars}'"]
      ])
    end
  end

  it "reports a separator right below text and Markdown with a small mistake" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "talk.md")
      File.write(path, "---\ntheme: light\n---\n\n# A\n\ntext\n---\n\n##B\n\n| a | b |\n|---|\n| 1 | 2 |\n\n** bold **\n\n[site] (https://example.org)\n\n. . .\n")
      expect(described_class.static(Suada.compile(path)).sort_by(&:line).map { |row| [row.code, row.line, row.help] }).to eq([
        ["SU0817", 8, "leave a blank line above ---, or write ## before a heading"], ["SU0819", 10, "put a normal space after the # signs"],
        ["SU0819", 12, "write a row such as | --- | --- | below the heading row, with as many columns"],
        ["SU0819", 16, "remove the spaces just inside the ** signs"], ["SU0819", 18, "remove the space between ] and ("],
        ["SU0819", 20, "write +++ {carry} for a new step or --- for a new slide"]
      ])
      File.write(path, "# A\n\n++\n\n＋＋＋ {carry}\n\nーーー\n\n———\n\n[site] {k=a}\n")
      expect(described_class.static(Suada.compile(path)).map { |row| [row.line, row.help] }).to eq([
        *[3, 5, 7, 9].map { |line| [line, "write +++ {carry} for a new step or --- for a new slide"] }, [11, "remove the space between ] and {"]
      ])
      File.write(path, "# A\n\nC++ and i++\n\n— a dash\n\n++i\n\nスーーー\n\n[1] {k} and x_{k=1}\n")
      expect(described_class.static(Suada.compile(path))).to eq([])
      File.write(path, "# A\n\nMore\n====\n\nLess\n-----\n\n2 ** 3, |x| and #tag\n\nAs in [1] (https://example.org)\n\n**bold**\n\n`** a **`\n\n- a\n---\n\n# B\n")
      expect(described_class.static(Suada.compile(path))).to eq([])
      File.write(path, "# A\n\n**Note**: secret\n")
      expect(described_class.static(Suada.compile(path)).map(&:code)).to eq(["SU0816"])
      File.write(path, "# A\n\n** a ** and [b] (https://example.org)\nthen ** c **\n\n![D](my d.png){width=50%}\n")
      expect(described_class.static(Suada.compile(path)).map { |row| [row.line, row.message[/'(.+)'/, 1]] }).to eq([
        [3, "** a **"], [3, "[b] (https://example.org)"], [4, "** c **"], [6, "![D](my d.png)"]
      ])
    end
  end

  it "reports lists and formulas that Markdown reads as text" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "talk.md")
      File.write(path, "# A\n\n・a\n・b\n\n-c\n-d\n\n\\[\nx^2\n\\]\n\nso \\(y_1\\) is\n")
      expect(described_class.static(Suada.compile(path)).sort_by(&:line).map { |row| [row.code, row.line, row.message, row.help] }).to eq([
        ["SU0819", 3, "the lines from '・a' become one line", "start each line with - and a normal space"],
        ["SU0819", 6, "the lines from '-c' become one line", "start each line with - and a normal space"],
        ["SU0819", 9, "the audience can see '\\[' instead of a formula", "put the formula between $$ and $$"],
        ["SU0819", 13, "the audience can see '\\(y_1\\)' instead of a formula", "put the formula between $ and $"]
      ])
      File.write(path, "# A\n\n・a<br>\n・b\n\n・c\n\n-5\n-3\n\n1.5\n2.5\n\n- d\n- e\n\n$$\n-x\n-y\n$$\n\n\\[link\\] and `\\(x_1\\)`\n\n＃tag\n\n```\n・f\n・g\n```\n")
      expect(described_class.static(Suada.compile(path))).to eq([])
      File.write(path, "---\nbreaks: true\n---\n\n# A\n\n・a\n・b\n")
      expect(described_class.static(Suada.compile(path))).to eq([])
    end
  end

  it "reports a comment without its end that hides a slide or shows on one" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "talk.md")
      File.write(path, "# A\n\n<!-- first\n\n---\n\n# Hidden\n\n<!-- second -->\n\n---\n\n# B\n\n<!-- fine -->\n\nText <!-- shown\n\n---\n\n# C\n\n<!- shown -->\n\nUse `<!--` here\n\n<!--\n---\n\n# Put aside\n-->\n")
      expect(described_class.static(Suada.compile(path)).map { |row| [row.code, row.line, row.message, row.help] }).to eq([
        ["SU0822", 3, "the comment hides everything up to the end of the next comment", "end the comment with -->"],
        ["SU0816", 17, "the audience can see '<!-- shown'", "put the comment on its own line, between <!-- and -->"],
        ["SU0816", 23, "the audience can see '<!- shown -->'", "put the comment on its own line, between <!-- and -->"]
      ])
    end
  end

  it "reports page settings that lack their braces" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "talk.md")
      File.write(path, ["\"font_size\": 26", "Key: greet everyone", '"Hello": say it twice', '{"layout":"center"}'].map { |note| "# A\n\n<!-- #{note} -->\n" }.join("\n---\n\n"))
      expect(described_class.source_rows(Suada.compile(path)).map { |row| row.values_at("rule", "slide", "message") }).to eq([
        ["ignored-directive", 1, "'font_size' has no effect and becomes a speaker note"]
      ])
    end
  end

  it "reports the end of a title that YAML reads as a comment" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "talk.md")
      settings = ["title: Meetup #3", "description: C# and F#", "author: Mika # the host", 'footer: "Room #2"', "theme: light #dark"]
      File.write(path, "---\n#{settings.join("\n")}\n---\n# A\n\nfooter: Room #2\n")
      rows = described_class.source_rows(Suada.compile(path))
      expect(rows.map { |row| row.values_at("rule", "line", "message", "help") }).to eq([
        ["lost-text", 2, "YAML reads '#3' as a comment, so it is not part of the title", 'put the value in quotes: title: "Meetup #3"']
      ])
    end
  end

  it "reports text that the slide shows above the code or image before it" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      code = "```ruby\n1\n```"
      slides = ["# Code\n\nBefore\n\n#{code}\n\nAfter\n\nLast", "# Below\n\nBefore\n\n#{code}\n\n::: {slot=below}\nAfter\n:::",
                "# Steps\n\n![A](a.svg)\n\n+++\n\n# Steps\n\n![A](a.svg)\n\nAfter\n\n+++\n\n# Steps\n\n![A](a.svg)\n\nAfter",
                "<!-- {\"layout\":\"columns\"} -->\n# Columns\n\n::: {slot=left}\n#{code}\n:::\n\n::: {slot=right}\nAfter\n:::"]
      File.write(path, slides.join("\n\n---\n\n"))
      File.write(File.join(dir, "a.svg"), '<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40"></svg>')
      rows = described_class.source_rows(Suada.compile(path))
      expect(rows.map { |row| row.values_at("rule", "key", "step", "line", "message") }).to eq([
        ["moved-text", "code", 1, 9, "this text comes after the code in the Markdown, but the slide shows it above"],
        ["moved-text", "steps", 2, 39, "this text comes after the image in the Markdown, but the slide shows it above"]
      ])
    end
  end

  it "looks for the footnotes that are lost on each slide" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, "# A\n\nText[^1]\n\n[^1]: Shown\n\n[^1]: Second\n\n---\n\n# B\n\nText\n\n[^1]: Alone\n\n---\n\n# C\n\nText[^Note]\n\n[^note]: Shown\n")
      rows = described_class.source_rows(Suada.compile(path))
      expect(rows.map { |row| row.values_at("line", "message") }).to eq([
        [7, "the slide already has a footnote '1', so this one does not appear"], [15, "no text refers to footnote '1', so it does not appear"]
      ])
    end
  end

  it "reports a left side that covers the right side" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      slides = ["Averyverylongwordwithoutanyspaces" * 3, "::: {use=map}\n| Drink | Price |\n| --- | --- |\n| Latte | €4 |\n:::", "| #{%w[Alpha Beta Gamma Delta Epsilon Zeta Eta Theta Iota Kappa Lambda Mu Nu Xi Omicron].join(" | ")} |\n|#{" --- |" * 15}"].map do |left|
        %(<!-- {"layout":"columns"} -->\n# A\n\n::: {slot=left}\n#{left}\n:::\n\n::: {slot=right}\nText\n:::\n)
      end
      File.write(path, "---\ntheme: light\n---\n#{slides.join("\n---\n\n")}")
      reports = described_class.run(Suada::Pipeline::Session.new(path, preview: true).compile, path)
      expect(reports.map { |report| [report.code, report.severity, report.slide_number, report.message] }).to match(
        [["SU0801", "error", 3, /\Athe left side covers the right side by \d+px\z/]]
      )
    end
  end

  it "reports text that covers the footer before it leaves the slide" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      slides = [10, 11].map { |count| "# Items\n\n#{"- Item number one\n" * count}" }
      File.write(path, "---\ntheme: light\nfooter: Example Inc.\npage_numbers: true\n---\n#{slides.join("\n---\n\n")}")
      reports = described_class.run(Suada::Pipeline::Session.new(path, preview: true).compile, path)
      expect(reports.map { |report| [report.slide_number, report.message] }).to eq([[2, "text overlaps the footer or page number"]])
    end
  end

  it "explains a deck whose CSS replaced the built-in styles" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      Dir.mkdir(File.join(dir, "css"))
      File.write(File.join(dir, "css", "local.css"), "h1 { font-size: 60px }")
      codes = lambda do |text|
        File.write(path, text)
        described_class.run(Suada.compile(path), path).map(&:code)
      end
      expect(codes.call("# A")).to include("SU0818")
      expect(codes.call("---\ntheme: light\n---\n# A")).not_to include("SU0818")
      Dir.mkdir(File.join(dir, "layouts"))
      File.write(File.join(dir, "layouts", "own.html"), '<section class="own"><h1><slot name="title" accepts="inline" arity="1"></slot></h1></section>')
      expect(codes.call('<!-- {"layout":"own"} -->' + "\n# A")).not_to include("SU0818")
    end
  end

  it "names the line of a stylesheet that browsers cannot read" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path, css = File.join(dir, "deck.md"), File.join(dir, "css", "local.css")
      Dir.mkdir(File.join(dir, "css"))
      File.write(path, "---\ntheme: light\n---\n# A")
      File.write(css, "h1 { margin: 0 }\nh1 { color red }\n")
      expect(described_class.run(Suada.compile(path), path).map { |finding| [finding.code, finding.file, finding.line] }).to eq([["SU0824", css, 2]])
      File.write(File.join(dir, "suada.yml"), "lint:\n  broken-style: off\n")
      expect(described_class.run(Suada.compile(path), path)).to eq([])
    end
  end

  it "reports cut-off formulas, squeezed images and only the deck's own unused layouts" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(File.join(dir, "image.svg"), '<svg xmlns="http://www.w3.org/2000/svg" width="6000" height="4000"></svg>')
      File.write(File.join(dir, "band.svg"), '<svg xmlns="http://www.w3.org/2000/svg" width="4000" height="200"></svg>')
      Dir.mkdir(File.join(dir, "layouts"))
      %w[used spare].each do |name|
        File.write(File.join(dir, "layouts", "#{name}.html"), '<section class="suada-slide"><h1><slot name="title" accepts="inline" arity="1"></slot></h1></section>')
      end
      lint = lambda do |text|
        File.write(path, "---\ntheme: light\n---\n#{text}")
        described_class.run(Suada::Pipeline::Session.new(path, preview: true).compile, path).map { |report| "#{report.code} #{report.message}" }
      end
      sum = 40.times.map { |i| "x_{#{i}}" }.join(" + ")
      list = 9.times.map { |i| "- Item #{i}" }.join("\n")

      reports = lint.call(%(# Formula\n\n$$\n#{sum}\n$$\n\n---\n\n# Image\n\n#{list}\n\n![Large](image.svg)\n\n---\n\n# Band\n\n![Wide](band.svg)))
      expect(reports).to contain_exactly(/\ASU0801 text overflows by \d{3,}px\z/, /\ASU0801 text leaves only \d+px of height for the image\z/,
                                         "SU0807 layout 'spare' is not used", "SU0807 layout 'used' is not used")
      File.write(path, "---\ntheme: light\naspect_ratio: '9:16'\n---\n# Pair\n\n![A](image.svg) ![B](image.svg)\n")
      expect(described_class.run(Suada::Pipeline::Session.new(path, preview: true).compile, path).map(&:message).grep(/leaves only/)).to be_empty
      expect(lint.call("# Image\n\n#{list}\n\n![Large](image.svg \"Source\")").grep(/leaves only/).size).to eq(1)
      marp = lint.call("# One\n\n![bg](band.svg)\n\n---\n\n# Two\n\n![w:200 Sales](band.svg)\n\n---\n\n# Three\n\n![Sales, bg removed](band.svg)")
      expect(marp.grep(/SU0804/)).to match([/'bg' contains Marp keywords/, /'w:200 Sales' contains Marp keywords/])
      notes = lint.call("# One\n\nNote: secret\n\n---\n\n# Two\n\n???\nsecret\n\n---\n\n# Three\n\nNotable\n\n> Note: quoted\n\n<!-- Note: hidden -->")
      expect(notes.grep(/SU0816/)).to match([/after 'Note:'/, /after '\?\?\?'/])
      markup = lint.call(["# A {.center}\n\nText", "# [fit] B\n\nText", "# C\n\none\n\n--\n\ntwo", "# D\n\none\n\n. . .\n\ntwo", "# R\n\none\n\n::right::\n\ntwo", "# F\n\nText[^typo]", "# E\n\nUse `--` and {braces} -- here\n\n`. . .`", "# S\n\n{{< own 1 >}} text\n\n`{{< own 2 >}}`", "# I\n\n![A](my image.svg)", "# J\n\n![A](image.svg) {width=50%}"].join("\n\n---\n\n"))
      expect(markup.grep(/SU0819/)).to eq(["{.center}", "[fit]", "--", ". . .", "::right::", "[^typo]", "{{< own 1 >}}", "![A](my image.svg)", "{width=50%}"].map { |text| "SU0819 the audience can see '#{text}'" })
      settings = lint.call("<!-- _class: lead -->\n<!-- layout: center -->\n# One\n\n^ secret\n\n---\n\n<!-- .slide: data-state=\"a\" -->\n# Two\n\nText\n\n---\n\n# Three\n\nText\n\n<!-- Classes: say hello -->")
      expect(settings.grep(/SU081[67]/)).to contain_exactly(/after '\^'/, /'_class' has no effect/, /'layout' has no effect/, /'.slide' has no effect/)
      expect(lint.call(%(<!-- {"layout":"used"} -->\n# Own))).to eq(["SU0807 layout 'spare' is not used"])
    end
  end
end
