# frozen_string_literal: true

require "suada/cli"
require "suada/migration"

RSpec.describe Suada::Migration::Marp do
  def slides(text) = described_class.convert(text).split("\n---\n\n").drop(1)

  it "converts a deck that then compiles" do
    marp = <<~'MARKDOWN'
      ---
      marp: true
      theme: gaia
      title:
      paginate: true
      _paginate: false
      _class: lead
      size: 4:3
      ---

      # <!-- fit --> Report

      Sales team

      ---

      ![bg right:40%](a.svg)

      ## Split

      Text

      <!-- Say hello. -->

      ---

      ![bg blur](a.svg)

      Words

      ---

      # Sizes

      ![w:300 h:auto A chart](a.svg "Source")

      [![height:50% B](a.svg)](https://example.com)

      * First
      * Second

      ```md
      ---
      ![w:300 A](a.svg)
      <!-- _class: lead -->
      ```
    MARKDOWN
    expect(described_class.convert(marp).lines.first(8).join).to eq(%(---\ntheme: light\naspect_ratio: "4:3"\npage_numbers: true\nbreaks: true\n---\n\n<!-- {"layout":"center","footer":false} -->\n))
    title, split, photo, sizes = slides(marp)
    expect(title).to end_with("# Report\n\nSales team\n")
    expect(split).to eq(%(<!-- {"layout":"columns","widths":"3:2"} -->\n## Split\n\n::: {slot=left}\nText\n\n<!-- Say hello. -->\n:::\n\n::: {slot=right}\n![](a.svg)\n:::\n))
    expect(photo).to eq(%(<!-- {"background":"a.svg","layout":"untitled"} -->\nWords\n))
    expect(sizes).to include('{"reveal":true,"layout":"stack"}', '![A chart](a.svg "Source"){width=300px}', "[![B](a.svg)](https://example.com){height=50%}",
                             "```md\n---\n![w:300 A](a.svg)\n<!-- _class: lead -->\n```")
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "a.svg"), '<svg xmlns="http://www.w3.org/2000/svg" width="20" height="10"/>')
      File.write(File.join(dir, "deck.md"), described_class.convert(marp))
      deck = Suada.compile(File.join(dir, "deck.md"))
      expect(deck.slides.map { |slide| slide.steps.last.layout.to_s }).to eq(%w[center columns untitled stack])
      expect(deck.slides[1].notes).to eq("Say hello.")
    end
  end

  it "darkens a photo that Marp shows with less brightness" do
    settings = ->(filter) { described_class.convert("![bg #{filter}](a.png)\n# A\n")[/<!-- (.*) -->/, 1] }
    expect(["brightness:.5", "brightness:0.4 blur", "brightness:50%"].map(&settings)).to all(eq('{"background":"a.png","dim":true}'))
    expect(described_class.convert("![bg brightness:.5](#abc)\n# A\n")).to include('{"background":"#abc"}')
    expect(["brightness:1.2", "brightness:120%", "brightness", "blur:5px"].map(&settings)).to all(eq('{"background":"a.png"}'))
  end

  it "leaves out classes that belong to the CSS of the old deck" do
    text = described_class.convert("---\nmarp: true\nclass: lead\n---\n# A\n\n---\n\n<!-- _class: wide -->\n# B\n\n---\n\n<!--\nclass: wide\nSay hello\n\nThen wait\n-->\n# C\n\n---\n\n# D\n")
    expect(text.split("---\n\n").drop(1).map(&:strip)).to eq(["<!-- {\"layout\":\"center\"} -->\n# A", "# B", "<!--\nSay hello\n\nThen wait\n-->\n# C", "# D"])
    codes = "Write `<!-- _class: wide -->`, `<!-- fit -->`, `![bg](a.png)` or `![w:9 A](a.png)`.\n"
    expect(described_class.convert("# A\n\n#{codes}")).to end_with("---\n\n# A\n\n#{codes}")
  end

  it "starts a slide at each heading that headingDivider names" do
    body = "# A\n\nText\n## B\n\n### C\n\n```md\n# code\n```\n\n---\n\n<!-- _class: lead -->\n## D\n\n# E\n"
    titles = ->(value) { described_class.convert("---\nheadingDivider: #{value}\n---\n#{body}").split("\n---\n\n").drop(1).map { |text| text.scan(/^#+ ([A-E])/).join } }
    expect(["2", "[2]", "[1, 3]", "\n  - 3", "false"].map(&titles)).to eq([%w[A BC D E], %w[A BC DE], %w[AB C D E], %w[AB C DE], %w[ABC DE]])
  end

  it "reads the settings of the deck from a comment at the start" do
    convert = ->(text) { described_class.convert(text) }
    settings = "theme: gaia\nsize: 4:3\npaginate: true\nfooter: Team\nheadingDivider:\n  - 2\n"
    expect(convert.call("<!--\n#{settings}-->\n# A\n\n## B\n")).to eq(convert.call("---\n#{settings}---\n# A\n\n## B\n"))
    expect(convert.call("---\nmarp: true\nsize: 16:9\n---\n\n<!-- size: 4:3 -->\n# A\n")).to eq(%(---\naspect_ratio: "4:3"\nbreaks: true\n---\n\n# A\n))
    ["<!-- Title: say hello -->\n# A\n", "<!--\ntitle: One\nnotes: Two\n-->\n# A\n"].each { |text| expect(convert.call(text)).to eq("---\nbreaks: true\n---\n\n#{text}") }
  end

  it "ignores the images in comments" do
    text = described_class.convert("# A\n\n<!-- ![bg](old.png) -->\n\n---\n\n<!--\n![bg](old.png) ![w:9 B](b.png)\n-->\n![bg](new.png)\n# B\n")
    expect(text.split("---\n\n").drop(1).map(&:strip)).to eq(["# A\n\n<!-- ![bg](old.png) -->", "<!-- {\"background\":\"new.png\"} -->\n<!--\n![bg](old.png) ![w:9 B](b.png)\n-->\n\n# B"])
  end

  it "keeps background colors until another one replaces them" do
    deck = %(---\nmarp: true\nbackgroundColor: "#1e2761"\n---\n# A\n\n---\n\n<!-- _backgroundColor: '#fff' -->\n# B\n\n---\n\n# C\n\n---\n\n<!-- backgroundColor: var(--x) -->\n# D\n\n---\n\n# E\n)
    text = described_class.convert(deck)
    expect(text.scan(/"background":"([^"]*)"/).flatten).to eq(%w[#1e2761 #fff #1e2761])
    expect(text.scan("backgroundColor")).to eq(["backgroundColor"])
    expect(described_class.convert("---\nmarp: true\nbackgroundColor: Navy\n---\n# A\n\n---\n\n<!-- _backgroundColor: white -->\n# B\n").scan(/"background":"([^"]*)"/).flatten).to eq(%w[#000080 #ffffff])
  end

  it "keeps the inverted colors of a deck and of single slides" do
    settings = ->(head, *bodies) { described_class.convert("---\nmarp: true\n#{head}---\n#{bodies.join("\n\n---\n\n")}\n").then { |text| [text[/^theme: .*/], text.scan(/<!-- (\{.*\}) -->/).flatten] } }
    expect(settings.call("class: invert\n", "# A")).to eq(["theme: dark", []])
    expect(settings.call("theme: gaia\nclass: lead invert\n", "# A", "<!-- class: lead -->\n# B"))
      .to eq(["theme: dark", ['{"layout":"center"}', '{"layout":"center","background":"#faf9f5"}']])
    expect(settings.call("theme: gaia\n", "<!-- _class: invert -->\n# A", "<!-- _class: invert lead -->\n![bg](a.png)\n# B", "# C"))
      .to eq(["theme: light", ['{"background":"#171a20"}', '{"layout":"center","background":"a.png","dim":true}']])
  end

  it "turns a scoped text size into font_size and leaves other styles out" do
    size = ->(css) { described_class.convert("<style scoped>\n#{css}\n</style>\n# A\n").split("---\n", 3).last }
    expect(size.call("section { font-size: 24px; }")).to eq("\n<!-- {\"font_size\":24} -->\n# A\n")
    expect(size.call("section {\n  font-size: 20px\n}\ntable { width: 100%; }")).to eq("\n<!-- {\"font_size\":20} -->\n# A\n")
    ["section { font-size: 4px; }", "section { font-size: 80%; }", "section h1 { font-size: 24px; }"].each { |css| expect(size.call(css)).to eq("\n# A\n") }
  end

  it "writes only the settings that Suada knows" do
    head = ->(lines) { described_class.convert("---\nmarp: true\n#{lines}\n---\n# A\n").split("---\n")[1].lines(chomp: true) - ["breaks: true"] }
    {
      "theme: my-theme # mine\nname: x\ncolor: #fff\nstyle: |\n  section {\n    color: red;\n  }\n\n  h1 { color: blue }\ntitle: One: two" => ['title: "One: two"', "theme: light"],
      "header: '**Team** [site](https://example.com)'\nfooter: \"A &amp; B\"" => ['footer: "Team site · A & B"'],
      "header: ![h:20](a.png) Name\nfooter: ''" => ["logo: a.png", "footer: Name"], "class:\n  - invert\n  - wide" => ["theme: dark"],
      "paginate: skip\nheadingDivider: 2" => [], "size: 16:9" => ['aspect_ratio: "16:9"']
    }.each { |before, after| expect(head.call(before)).to eq(after), before }
  end

  it "uses the background image of the deck on each slide without one of its own" do
    text = described_class.convert("---\nbackgroundImage: url('a.png')\n---\n# A\n\n---\n\n![bg](b.png)\n# B\n\n---\n\n<!-- _backgroundImage: none -->\n# C\n\n---\n\n<!-- backgroundImage: url(\"c.png\") -->\n# D\n\n---\n\n# E\n")
    expect(text.split("\n---\n").drop(1).map { |slide| slide[/"background":"([^"]*)"/, 1] }).to eq(["a.png", "b.png", nil, "c.png", "c.png"])
  end

  it "replaces HTML that Markdown can express and keeps the notes" do
    {
      "<br>\n\n<div style=\"color: red\">\n\nText <b>bold</b>\n\n</div>" => "Text **bold**", '<img src="/a.png" width="300">' => "![](/a.png){width=300px}",
      "- a <!-- say a -->\n- b\n\n<!-- say b -->" => "- a\n- b\n\n<!-- say a -->\n\n<!--\nsay b\n-->", "<b>x</b>\n\n$${a}$$" => "**x**\n\n$${a}$$",
      "<center>\n\n```html {x}\n<div>\n```\n\n</center>" => "```html {x}\n<div>\n```", "<Unknown>" => "<Unknown>"
    }.each { |before, after| expect(slides("# T\n\n#{before}\n").first).to eq("# T\n\n#{after}\n"), before }
  end

  it "converts an empty deck and slides without text" do
    expect(["", "<br>", "<!-- _class: lead -->", "<div></div>\n\n---\n"].map { |text| described_class.convert(text) }).to all(start_with("---\nbreaks: true\n---\n"))
  end

  it "reads a setting of the first slide that takes several lines" do
    expect(described_class.convert("---\n_class:\n  - lead\n  - 'x\n\n    y'\n---\n- a\n")).to end_with("<!-- {\"layout\":\"center\"} -->\n- a\n")
  end

  it "turns a row of two elements into columns" do
    row = ->(name, *cells) { "<div class=\"#{name}\">\n#{cells.map { |cell| "<div>\n\n#{cell}\n\n</div>\n" }.join}</div>" }
    expect(slides("# T\n\nIntro\n\n#{row.call('columns', "One\n\n```html\n</div>\n```", '<div>Two</div>')}\n\n<!-- note -->\n"))
      .to eq(["<!-- {\"layout\":\"columns\"} -->\n# T\n\n::: {slot=left}\nIntro\n\nOne\n\n```html\n</div>\n```\n:::\n\n::: {slot=right}\nTwo\n:::\n\n<!-- note -->\n"])
    [row.call("columns", "One", "Two", "Three"), row.call("box", "One", "Two"), "#{row.call('grid', 'One', 'Two')}\n\nAfter", "```html\n#{row.call('grid', 'One', 'Two')}\n```"]
      .each { |text| expect(slides("# T\n\n#{text}\n").first).not_to include("slot="), text }
  end

  it "keeps the order of slides on which text, code and images take turns" do
    code = "```ruby\n1\n```\n"
    layout = ->(text) { slides(text).first[/"layout":"(\w+)"/, 1] }
    ["# A\n\n#{code}\nB\n\n#{code}", "# A\n\n![](a.png)\n\n#{code}", "![](a.png)\n\n# A\n\nB\n"].each { |text| expect(layout.call(text)).to eq("stack"), text }
    ["# A\n\nB\n\n#{code}\n![](a.png)\n\nC\n", "# A\n\nB\n"].each { |text| expect(layout.call(text)).to be_nil, text }
    expect(layout.call("<!-- _class: lead -->\n# A\n\n#{code}\nB\n\n#{code}")).to eq("center")
  end

  it "keeps text below the code or the image that it follows" do
    code = "```ruby\n1\n```\n"
    below = "::: {slot=below}\nAfter\n:::\n"
    expect(slides("# A\n\nBefore\n\n#{code}\nAfter\n")).to eq(["# A\n\nBefore\n\n#{code}\n#{below}"])
    expect(slides("# A\n\n![w:200](a.png)\n\nAfter\n")).to eq(["# A\n\n![](a.png){width=200px}\n\n#{below}"])
    expect(slides("# A\n\n#{code}\nAfter[^1]\n\n[^1]: Source\n").first).to end_with("After[^1]\n:::\n\n[^1]: Source\n")
    ["# A\n\n#{code}\n<!-- Note -->\n", "# A\n\n- one\n\n  ```\n  1\n  ```\n\n  more\n", "![w:200](a.png)\n\n# A\n\nAfter\n",
     "![bg right](a.png)\n\n# A\n\n#{code}\nAfter\n"].each { |text| expect(slides(text).join).not_to include("slot=below") }
    expect(slides("# A\n\n#{code}\n## B\n\nText\n").first).to end_with("::: {slot=below}\n## B\n\nText\n:::\n")
    expect(slides("## A\n\n#{code}\n# B\n\nText\n").first).not_to include("slot=below")
  end

  it "converts blank slides, underlined headings and images side by side" do
    ["---\nmarp: true\n---\n# A\n\n---", "---\nmarp: true\n---\n# A\n\n---\n", "---\nmarp: true\n---\n---\n# A\n"].each do |text|
      expect(described_class.convert(text)).to include("# A\n"), text
    end
    expect(described_class.convert("Title\n---\n\nText\n")).to eq("---\nbreaks: true\n---\n\nTitle\n---\n\nText\n")
    expect(slides("# A\n\n![](a.png)\n\n![](b.png) ![](c.png)\n")).to eq(["# A\n\n![](a.png)\n\n![](b.png) ![](c.png)\n"])
  end

  it "keeps what has no equivalent and applies a class to the following slides" do
    first, second, third = slides("---\nfooter: Team\npaginate: true\n---\n<!-- _color: red\n_paginate: false -->\n# A\n\n![bg](a.png) ![bg](b.png)\n\n---\n\n<!-- class: lead -->\n# B\n\n---\n\n# C\n")
    expect(first).to include("_color: red", "_paginate: false", "![bg](a.png) ![bg](b.png)")
    expect([second, third]).to all(start_with('<!-- {"layout":"center"} -->'))
    expect(described_class.convert("---\nsize: 4K\n---\n# Only\n")).to start_with(%(---\naspect_ratio: "16:9"\n))
    expect(described_class.convert("---\nfooter: ![width:80px](images/logo.png)\n---\n# Only\n")).to start_with("---\nlogo: images/logo.png\n")
    expect(described_class.convert("# Only\n")).to eq("---\nbreaks: true\n---\n\n# Only\n")
  end

  it "names the styles that the new deck does not have" do
    Dir.mktmpdir do |dir|
      source = File.join(dir, "talk.md")
      run = ->(text, from) { File.write(source, text) && Suada::CLI.start(["migrate", source, "--from", from]) }
      expect { run.call("---\ntheme: 'mine' # own\nstyle: |\n  h1 { color: red }\n---\n# A\n", "marp") }.to output(/^left out: CSS, theme 'mine'\. Put/).to_stdout
      expect { run.call("---\ntheme: seriph\n---\n# A\n\n<style>\nh1 { color: red }\n</style>\n<script setup>\n</script>\n<arrow x1=\"1\" />\n<v-drag-arrow />\n", "slidev") }.to output(/^left out: CSS, scripts, 2 arrows, theme 'seriph'\./).to_stdout
      expect { run.call("---\ntheme: gaia\n---\n# A\n\n```html\n<style>\n```\n", "marp") }.not_to output(/left out/).to_stdout
    end
  end

  it "writes a new file next to the original and never replaces one" do
    Dir.mktmpdir do |dir|
      source = File.join(dir, "talk.md")
      target = File.join(dir, "deck.md")
      File.write(source, "---\nmarp: true\n---\n# A\n")
      expect { expect(Suada::CLI.start(["migrate", source, "--from", "marp", "-o", target])).to eq(0) }.to output(/suada check/).to_stdout
      expect(File.read(source)).to include("marp: true")
      expect(File.read(target)).not_to include("marp")
      expect { expect(Suada::CLI.start(["migrate", source, "--from", "marp", "-o", target])).to eq(2) }.to output(/already exists/).to_stderr
      expect { expect(Suada::CLI.start(["migrate", source, "--from", "marp", "-o", File.join(Dir.tmpdir, "other.md")])).to eq(2) }.to output(/folder of the original/).to_stderr
      long = File.join(dir, "#{'x' * 300}.md")
      expect { expect(Suada::CLI.start(["migrate", source, "--from", "marp", "-o", long])).to eq(1) }.to output(/check that you can write/).to_stderr
    end
  end
end
