# frozen_string_literal: true

require "suada/pipeline"
require "suada/diagnostics"
require "tmpdir"

RSpec.describe Suada::Parser do
  def parse(text)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.binwrite(path, text)
      Suada::Deck::Parsed.parse(Suada::Source.read(path))
    end
  end

  it "keeps some plain HTML tags and rejects tags with attributes or without a partner" do
    heading, table, list = parse("# Long<br>title H<sub>2</sub>O\n\n| a |\n|---|\n| x<BR/>y |\n\n- **<kbd>Ctrl</kbd>** [x<sup>2</sup>]{k=v} `<br>`").slides.first.fragments
    expect([heading.text, heading.inline_html]).to eq(["Long title H2O", "Long<br>\ntitle H<sub>2</sub>O"])
    expect(table.html).to include("x<br>\ny")
    expect(list.html).to include("<strong><kbd>Ctrl</kbd></strong>", "x<sup>2</sup></span>", "<code>&lt;br&gt;</code>")
    ["a <sub>x", "a </sub>", "**<sub>x** y</sub>", "<sub><sup>x</sub></sup>", "a<br class=\"x\">b", "<sub onclick=\"x\">a</sub>", "a <b>x</b>"].each do |text|
      expect { parse("# T\n\n#{text}") }.to raise_error(Suada::BuildError, /HTML/) { |error| expect(error.line).to eq(3) }
    end
  end

  it "shows how to write a setting that YAML rejects or reads in another way" do
    {
      "title: 第1回: 概要" => 'title: "第1回: 概要"', "title: @me" => 'title: "@me"', 'title: "a" b' => 'title: "\"a\" b"', "title: 'It's'" => %(title: "It's"),
      "footer: #1 tool" => 'footer: "#1 tool"', "title: ! wow" => 'title: "! wow"', "title: [a]" => 'title: "[a]"', "title:foo" => "title: foo", "title：概要" => "title: 概要"
    }.each do |row, fixed|
      expect { parse("---\nbreaks: true\n#{row}\nlang: ja\n---\n# T\n") }.to raise_error(Suada::BuildError) { |error|
        expect([error.line, error.help]).to match([3, end_with(": #{fixed}")])
      }
      expect(parse("---\nbreaks: true\n#{fixed}\n---\n# T\n").settings.values_at(:title, :footer).compact).to eq([Psych.load(fixed).values.first])
    end
    expect { parse("---\ntitle: \"\"\n---\n# T\n") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to eq("write some text") }
  end

  it "rejects a code block that hides the next slide, step or slot and accepts Markdown examples" do
    code = "# A\n\n```ruby\nputs 1\n"
    { "---\n\n# B\n" => "---", "---\n\n# B\n\n```ruby\nputs 2\n```\n" => "---", "+++ {carry}\n\nx\n" => "+++ {carry}", ":::\n" => ":::" }.each do |rest, separator|
      expect { parse("#{code}\n#{rest}") }.to raise_error(Suada::BuildError, "code block is not closed before the '#{separator}' on line 6") { |error|
        expect([error.line, error.help]).to eq([3, "add a line with ``` after the code"])
      }
    end
    ["```yaml\n---\na: 1\n---\n```", "````markdown\n# X\n\n---\n\n```ruby\nputs 1\n```\n````", "```ruby\nputs 1"].each do |block|
      expect(parse("# A\n\n#{block}\n").slides.size).to eq(1)
    end
  end

  it "shows how to write slide settings with invalid JSON or values" do
    {
      '{"footer":False, "key":"a"}' => 'write <!-- {"footer":false,"key":"a"} -->',
      "{key: intro}" => 'write <!-- {"key":"intro"} -->', "{'key':'intro','skip':true,}" => 'write <!-- {"key":"intro","skip":true} -->',
      '{“section”: “はじめに”, time: 5}' => 'write <!-- {"section":"はじめに","time":5} -->', '{key: a, section: "It\'s"}' => "write one JSON object in a standalone HTML comment",
      '{"skip":"true"}' => "write true or false without quotes", '{"transition":"slide"}' => "use one of: cut, fade, morph"
    }.each do |settings, help|
      expect { parse("<!-- #{settings} -->\n# T\n") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to eq(help) }
    end
    { "::: flowchart" => "write ::: {use=flowchart}", ":::left" => /\{slot=left\}/, "::: notes" => "write <!-- Text --> for a speaker note",
      "::: {.columns}" => /\{slot=left\}/, "::: {.steps}" => "write ::: {use=steps}", "::: tip" => /> \[!TIP\]/, ":::message" => /> \[!NOTE\]/, "::: {.callout-warning}" => /> \[!WARNING\]/, ":::: {use=steps}" => /three colons/ }.each do |fence, help|
      expect { parse("# T\n\n#{fence}\nText\n:::\n") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to match(help) }
    end
    expect(["Navy", "#123"].map { |color| parse(%(<!-- {"background":"#{color}"} -->\n# T\n)).slides.first.settings[:background] }).to eq(["#000080", "#123"])
    expect { parse(%(<!-- {"background":"navyblu"} -->\n# T\n)) }.to raise_error(Suada::BuildError) { |error| expect(error.help).to start_with("did you mean 'navy'? write the path") }
    ["navyblue", "rgb(0, 0, 0)", "#12"].each { |color| expect { parse(%(<!-- {"background":"#{color}"} -->\n# T\n)) }.to raise_error(Suada::BuildError, /invalid value for 'background'/) }
    expect { parse("---\ntransition: slide\n---\n# T\n") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to eq("use one of: cut, fade, morph") }
    expect(parse("# T\n\n---\n\nnext: steps\n---\n").slides.last.fragments.first.text).to eq("next: steps")
    expect(Suada::Parser::PageSettings::KEYS - Suada::Parser::PageSettings::VALUES.keys).to eq(["transition"])
  end

  it "puts a reading above a word and in brackets where only the text remains" do
    heading, text = parse("# <ruby>漢字<rt>かんじ</rt></ruby>の話\n\nこれは\n<ruby>**東**<RT>とう</RT>京<rt>きょう</rt></ruby>\nです").slides.first.fragments
    expect(heading.text).to eq("漢字（かんじ）の話")
    expect(heading.inline_html).to eq("<ruby>漢字<rp>（</rp><rt>かんじ</rt><rp>）</rp></ruby>の話")
    expect(Nokogiri::HTML5.fragment(text.html).text.strip).to eq("これは東（とう）京（きょう）です")
    ["<rt>a</rt>", "<ruby>a<rt>b</ruby>", "<ruby>a<sub><rt>b</rt></sub></ruby>", "<ruby>a<rp>(</rp><rt>b</rt></ruby>"].each do |markdown|
      expect { parse("# T\n\nA #{markdown}") }.to raise_error(Suada::BuildError, %r{</?(?:rt|rp|ruby)>})
    end
  end

  it "suggests the Markdown for common HTML tags" do
    help = lambda do |text|
      parse("# T\n\n#{text}")
    rescue Suada::BuildError => e
      e.help
    end
    expect(help.call('A <img src="a.png"> B')).to include("![Description](image.png)")
    expect(help.call("<STYLE scoped>\nh1 {}\n</STYLE>")).to include("css/local.css", "theme: light")
    expect(help.call("<v-clicks>\n\n- a\n\n</v-clicks>")).to include('{"reveal":true}')
    expect(help.call("<h2>A</h2>")).to start_with("write one # for each level")
    expect(help.call("<Counter />")).to start_with("rewrite the content")
    # The advice for each tag leads to a slide that compiles.
    ["**text**", "*text*", "~~text~~", "`text`", "[text]{mark=a}", "- [ ] a", "```csv\na,b\n1,2\n```", "> a"].each { |text| expect(help.call(text)).not_to be_a(String), text }
    expect(help.call("A <!-- note -->")).to eq("put each comment on its own line")
    ["<!-- note", "<!-- note\n\n---\n\n# B", "<!-- note ->\n\ntext"].each { |text| expect(help.call(text)).to eq("end the comment with -->") }
  end

  it "highlights code inside lists and quotes like a code block of its own" do
    html = parse("# T\n\n- a\n\n  ```ruby\n  puts \"<&\"\n  ```\n\n> ```nope\n> <x>\n> ```").slides.first.fragments.drop(1).map(&:html).join
    expect(html).to include(%(<pre><code class="language-ruby highlight"><span class="nb">puts</span>), "&lt;&amp;", %(<pre lang="nope"><code>&lt;x&gt;))
    expect(html).not_to include("style=")
  end

  it "finds the language of code by a common name or a file extension" do
    expect(%w[ruby kt ps1 svg mysql python3 asm vba typ rubby].to_h { |name| [name, Suada::Language.find(name)&.tag] }).to eq(
      "ruby" => "ruby", "kt" => "kotlin", "ps1" => "powershell", "svg" => "xml", "mysql" => "sql", "python3" => "python",
      "asm" => "nasm", "vba" => "vb", "typ" => "plaintext", "rubby" => nil
    )
    expect(Suada::Language::ALIASES.values.uniq.reject { |name| Rouge::Lexer.find(name) }).to be_empty
  end

  it "numbers later slides that repeat an inferred key and leaves every other key alone" do
    deck = parse("# Ruby の話\n\n---\n\n# Ruby とは\n\n---\n\n# Ruby 2\n\n---\n\n<!-- {\"key\":\"last\"} -->\n# End\n\n---\n\n# Last")
    expect(deck.slides.map(&:key)).to eq(%w[ruby ruby-3 ruby-2 last last-2])
  end

  it "accepts every kind of line end" do
    text = "# One\n\nText\n\n---\n\n# Two\n\n- a\n- b\n"
    expect(["\r", "\r\n"].map { |line_end| parse(text.gsub("\n", line_end)).slides }).to all(eq(parse(text).slides))
  end

  it "tracks original lines, keys, breaks, notes and section times" do
    deck = parse(<<~MARKDOWN.gsub("\n", "\r\n").prepend("\uFEFF"))
      ---
      lang: ja
      breaks: true
      time: 90s
      ---
      <!-- {"section":"導入","time":"1m"} -->
      # 日本語
      一行
      二行

      <!-- 一 -->

      <!-- 二 -->

      ***

      <!-- {"draft":true} -->
      # Draft

      ---

      <!-- {"section":"結末","time":"30s","skip":true} -->
      ## *Last* `slide`
    MARKDOWN
    expect(deck.slides.map(&:key)).to eq(%w[slide-1 last-slide])
    expect(deck.slides.map(&:number)).to eq([1, 3])
    expect(deck.slides.first.fragments.first.line).to eq(7)
    expect(deck.slides.first.fragments.last.html).to include("<br")
    expect(deck.slides.first.notes).to eq("一\n\n二")
    expect(deck.settings.fetch(:sections)).to eq([
      { "name" => "導入", "plannedMs" => 60_000, "start" => 0, "end" => 0 },
      { "name" => "結末", "plannedMs" => 30_000, "start" => 1, "end" => 1 }
    ])
  end

  it "uses CommonMark block boundaries and keeps code intact in explicit slots" do
    deck = parse(<<~MARKDOWN)
      Setext
      ---

      > quote
      >
      > ---

      ::: {slot=left}
      ```ruby
      :::
      puts 1
      ```
      <!-- secret -->
      :::

      ![Fig](a.png)
    MARKDOWN
    slide = deck.slides.fetch(0)
    expect(slide.fragments.map(&:kind)).to eq(%i[heading blockquote slot_group image])
    group = slide.fragments[2]
    expect(group.slot).to eq("left")
    expect(group.children.first.source).to eq(":::\nputs 1\n")
    expect(slide.notes).to eq("secret")
    expect(slide.fragments.last.src).to eq("a.png")
  end

  it "classifies each supported block and preserves inline markup" do
    slide = parse("# *A* B\n\nparagraph\n\n- item\n\n| col |\n| --- |\n| cell |\n").slides.first
    expect(slide.fragments.map(&:kind)).to eq(%i[heading paragraph list table])
    expect(slide.fragments.first.inline_html).to include("<em>A</em> B")
  end

  {
    "frontmatter with a typo" => ["---\nunknown: setting\n---\n# Hi", 2],
    "a repeated YAML setting" => ["---\nlang: en\nlang: ja\n---\n# Hi", 3],
    "unclosed frontmatter" => ["---\ntitle: A\n# Hi", 1],
    "a frontmatter list" => ["---\n- a\n---\n# Hi", 2],
    "a frontmatter list as a name" => ["---\n? [a]\n: 1\n---\n# Hi", 2],
    "a reserved character in the frontmatter" => ["---\nlang: en\ntitle: \u{F0001}\n---\n# Hi", 3],
    "a deck without slides" => ["---\nlang: en\n---\n", 4],
    "nested frontmatter" => ["---\ncss: [base.css]\n---\n# Hi", 2],
    "invalid encoding" => ["# A\n\xFF".b, 2],
    "a video inside text" => ["# A\n\nvideo: ![demo](a.mp4)", 3],
    "raw HTML in a list" => ["# A\n\n- <b>x</b>", 3],
    "raw HTML in a quote" => ["# A\n\n> <div>test</div>", 3],
    "an unsupported code decoration" => ["# A\n\n```ruby {2}\nputs 2\n```", 3],
    "a NUL character in a language" => ["# A\n\n```ru\0by\nq\n```", 3],
    "an unknown language" => ["# A\n\n```xyz-linguistic\nq\n```", 3],
    "an unsupported fence" => ["# A\n\n::: {reveal}", 3],
    "nested slot fences" => ["::: {slot=a}\n::: {slot=b}\n", 2],
    "a closing fence alone" => ["# A\n\n:::", 3],
    "an empty first step" => ["+++\n# A", 1],
    "an empty step" => ["# A\n\n+++\n\n+++\n# B", 3],
    "a repeated step name" => ["# A\n\n+++ {name=a}\n# B\n\n+++ {name=a}\n# C", 6],
    "a setting within a slot" => ["::: {slot=a}\n<!-- {} -->\n:::", 2],
    "a second page setting" => ["<!-- {} -->\n<!-- {} -->\n# A", 2],
    "a broken page setting" => ["<!-- {bad -->\n# A", 1],
    "an unknown page setting" => ['<!-- {"colour":"red"} -->', 1],
    "a number as a key" => ['<!-- {"key":1} -->', 1],
    "a number as a step name" => ['<!-- {"first_step":1} -->', 1],
    "a list as a layout" => ['<!-- {"layout":["center"]} -->', 1],
    "a number as a background" => ['<!-- {"background":1} -->', 1],
    "a font that is too small" => ['<!-- {"font_size":11} -->', 1],
    "a font that is too large" => ['<!-- {"font_size":201} -->', 1],
    "time without a section" => ['<!-- {"time":"1m"} -->', 1],
    "a section without the time that the others have" => ["<!-- {\"section\":\"a\",\"time\":1} -->\n# A\n\n---\n\n<!-- {\"section\":\"b\"} -->\n# B", 6],
    "draft with skip" => ["<!-- {\"draft\":true,\"skip\":true} -->\n\n---\n\n# A", 1],
    "draft with a section" => ["<!-- {\"draft\":true,\"section\":\"a\"} -->\n\n---\n\n# A", 1],
    "all drafts" => ['<!-- {"draft":true} -->', 1],
    "duplicate keys" => ["<!-- {\"key\":\"same\"} -->\n# A\n\n---\n\n<!-- {\"key\":\"same\"} -->\n# B", 6]
  }.each do |description, (input, line)|
    it "rejects #{description} on its source line" do
      expect { parse(input) }.to raise_error(Suada::BuildError) { |error| expect(error.line).to eq(line) }
    end
  end

  it "rejects inconsistent section markers and totals" do
    expect { parse("# One\n\n---\n\n<!-- {\"section\":\"two\",\"time\":1} -->\n# Two") }
      .to raise_error(Suada::BuildError, /first slide/)
    expect { parse("---\ntime: 2\n---\n<!-- {\"section\":\"one\",\"time\":1} -->\n# One") }
      .to raise_error(Suada::BuildError, /total/)
    [%w[2m 61s 1m1s], %w[1m 2m 2m], %w[1m1s 30s 30s]].each do |deck, section, total|
      expect { parse("---\ntime: #{deck}\n---\n<!-- {\"section\":\"one\",\"time\":\"#{section}\"} -->\n# One") }
        .to raise_error(Suada::BuildError, "section total #{total} does not match deck time #{deck}") { |error| expect(error.line).to eq(2) }
    end
  end

  it "reads planned times as minutes or as hours, minutes and seconds" do
    { "90" => 5_400_000, "2h" => 7_200_000, "1h1m1s" => 3_661_000, "45s" => 45_000 }.each do |text, milliseconds|
      expect(parse("---\ntime: #{text}\n---\n# A").settings.fetch(:time)).to eq(milliseconds), text
    end
    ['""', "1d", "1m1h", "-5"].each { |text| expect { parse("---\ntime: #{text}\n---\n# A") }.to raise_error(Suada::BuildError, /invalid time/), text }
  end

  it "accepts empty frontmatter and the values at the limits of a setting" do
    expect(parse("---\n---\n# A").slides.first.line).to eq(3)
    expect(parse("---\ndispatch: ranked\nsyntax_version: 1\nnotes: step\n---\n# A").settings).to include(dispatch: "ranked", syntax_version: 1, notes: "step")
    [12, 200].each { |size| expect(parse("<!-- {\"font_size\":#{size}} -->\n# A").slides.first.settings).to include(font_size: size) }
  end

  it "shows how to write names and files in the settings of a deck" do
    { "plugins: qr, mermaid" => "separate the names with spaces, as in plugins: qr mermaid", "plugins: [qr, mermaid]" => "separate the names with spaces, as in plugins: qr mermaid",
      "theme: css/my.css" => "write css: css/my.css to use a CSS file", "ratio: 4:3" => "did you mean 'aspect_ratio'?" }.each do |setting, help|
      expect { parse("---\n#{setting}\n---\n# A") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to eq(help) }
    end
  end

  it "explains a fence with other colons or braces" do
    { "::: use=bars" => "write ::: {use=bars}", "::: ｛use=bars｝" => "write ::: {use=bars}", ":: {use=bars}" => "three colons", "::{slot=left}" => "three colons" }.each do |fence, help|
      expect { parse("# A\n\n#{fence}\nText\n:::") }.to raise_error(Suada::BuildError, "unsupported fence '#{fence}'") { |error| expect(error.help).to include(help) }
    end
    expect(parse("# A\n\n:: Text\n\n```\n:: {use=bars}\n```").slides.size).to eq(1)
  end

  it "names the kind of a group that is not closed" do
    { "slot=a" => "slot", "use=box" => "component", "call=a" => "callout" }.each do |attributes, kind|
      expect { parse("# A\n\n::: {#{attributes}}\nText") }.to raise_error(Suada::BuildError, "unclosed #{kind} group") { |error| expect(error.line).to eq(3) }
    end
  end

  it "accepts sections without times and keeps the time of the deck" do
    deck = parse("---\ntime: 5m\n---\n<!-- {\"section\":\"one\"} -->\n# One\n\n---\n\n<!-- {\"section\":\"two\"} -->\n# Two")
    expect(deck.settings.fetch(:time)).to eq(300_000)
    expect(deck.settings.fetch(:sections).map { |section| section.values_at("name", "plannedMs", "start") }).to eq([["one", 0, 0], ["two", 0, 1]])
    expect(parse("<!-- {\"section\":\"one\"} -->\n# One").settings).not_to have_key(:time)
  end

  it "preserves file, line and message when adding slide context" do
    error = Suada::BuildError.new(kind: :parse, file: "/talk/deck.md", line: 7, message: "bad input", help: "fix it")
    text = Suada::Diagnostics.format(error.with_slide(2, "intro"), base_dir: "/talk", color: false)
    expect(text).to eq("error: deck.md:7, slide 2 ('intro'): bad input\n help: fix it\n")
    expect(error.slide_number).to be_nil
    expect(Suada::Diagnostics.format(error, color: true)).to include("\e[")
  end
end
