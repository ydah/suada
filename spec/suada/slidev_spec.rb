# frozen_string_literal: true

require "suada/cli"
require "suada/migration"

RSpec.describe Suada::Migration::Slidev do
  around { |example| Dir.mktmpdir { |dir| (@dir = dir) && example.run } }

  def write(name, text)
    path = File.join(@dir, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
    path
  end

  def convert(text) = described_class.convert(Suada::Source.read(write("talk.md", text)))

  # The converted slides after the first one, which Slidev shows as a cover.
  def slides(text) = convert("# Cover\n\n---\n\n#{text}").split("\n---\n\n").drop(2).map(&:strip)

  it "converts a deck that then compiles" do
    write("public/a.svg", '<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"/>')
    write("snippets/a.rb", "puts 1\nputs 2\n")
    write("pages/more.md", "# Imported\n\n![A](./b.svg)\n\n---\n\n# Second\n")
    write("pages/b.svg", '<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"/>')
    text = convert(<<~'MARKDOWN')
      ---
      theme: seriph
      title: "Milk: a guide"
      background: /a.svg
      colorSchema: dark
      aspectRatio: 4/3
      transition: fade-out
      highlighter: shiki
      ---

      # Milk

      <div class="abs-br m-6 flex gap-2">
        <a href="https://example.com" target="_blank"><carbon:logo-github /></a>
      </div>

      <!-- Say hello. -->

      ---
      layout: two-cols
      routeAlias: temperature
      ---

      # Temperature

      Left <!-- hidden -->

      ::right::

      <img src="/a.svg" width="98" alt="Steam">

      ---
      src: ./pages/more.md
      ---

      ---

      # Code

      <<< @/snippets/a.rb {1|2}

      ---
      hide: true
      ---

      # Later
    MARKDOWN
    expect(text.lines.first(10).join).to eq(<<~MARKDOWN)
      ---
      title: "Milk: a guide"
      theme: dark
      aspect_ratio: "4:3"
      transition: fade
      ---

      <!-- {"layout":"center","background":"public/a.svg","dim":true} -->
      # Milk

    MARKDOWN
    deck = Suada.compile(write("deck.md", text))
    expect(deck.slides.map(&:title)).to eq(["Milk", "Temperature", "Imported", "Second", "Code"])
    expect(deck.slides.map(&:notes)).to eq(["Say hello.", "", "", "", ""])
    expect(deck.slides[1].key).to eq("temperature")
    expect(text).to include("::: {slot=left}\nLeft\n:::\n\n::: {slot=right}\n![Steam](public/a.svg){width=128px}\n:::", "![A](pages/b.svg)")
    expect(deck.slides[4].steps.size).to eq(2)
  end

  it "separates slides where Slidev does" do
    text = "# A\n\n```md\n---\nlayout: x\n---\n```\n\n---\nlayout: center\n---\n\n# B\n\n<!--\n---\n-->\n\n---\n# C\n\n---\n\n# D"
    expect(described_class.split(text).map { |meta, body| [meta, body[/# \w/]] }).to eq([[{}, "# A"], [{ "layout" => "center" }, "# B"], [{}, "# C"], [{}, "# D"]])
  end

  it "finds no heading in code and links to pages from the Web" do
    expect(slides("```sh\n# note\n```").fetch(0)).to start_with('<!-- {"layout":"untitled"} -->')
    expect(slides("# A\n\n<iframe src=\"https://a.test/p\"></iframe>\n\n<hr>").fetch(0)).to eq("# A\n\n[https://a.test/p](https://a.test/p)")
  end

  it "converts an HTML table that Markdown can show" do
    head = "<table class=\"mt-4\">\n<thead>\n<tr><th>Drink</th><th>Price</th></tr>\n</thead>\n"
    rows = "<tr>\n  <td><strong>Latte</strong> &amp; <a href=\"/tea\">tea</a></td>\n  <td class=\"x\"><div>4 | 5</div><div>EUR</div></td>\n</tr>"
    expect(slides("## Menu\n\n#{head}<tbody>#{rows}<tr><td>Water</td></tr></tbody></table>\n\nAfter").first).to eq(
      "## Menu\n\n| Drink | Price |\n| --- | --- |\n| **Latte** &amp; [tea](/tea) | 4 \\| 5<br>EUR |\n| Water |\n\nAfter"
    )
    ['<tr><td colspan="2">A</td></tr>', "<tr v-click><td>A</td></tr>", "<tr><td><ul><li>A</li></ul></td></tr>", "<tr><td>1<td>2</tr>"].each do |row|
      expect(slides("## Menu\n\n#{head}#{row}</table>").first).to include("<table"), row
    end
  end

  it "gives an HTML table the empty headings that Markdown needs" do
    expect(slides("<table><tr></tr><tr><td>A</td></tr><tr><th>B</th><td>C</td></tr></table>").first).to end_with("|  |  |\n| --- | --- |\n| A |\n| B | C |")
    expect(slides("<table><tr><th>A</th></tr><tr><td>B</td><td>C</td></tr></table>").first).to end_with("| A |  |\n| --- | --- |\n| B | C |")
  end

  it "turns QR codes into code blocks for the plugin" do
    text = convert("# Links\n\n<div class=\"x\">\n<QRCode\n  :width=\"300\"\n  data=\"https://a.test/?a=1\"\n/>\n</div>\n\n---\n\n# More\n\n<QRCode value=\"b\"></QRCode>\n")
    expect(text).to start_with("---\ntheme: light\nplugins: qr\n---\n").and include("# Links\n\n```qr\nhttps://a.test/?a=1\n```\n", "# More\n\n```qr\nb\n```")
    expect(Suada.compile(write("deck.md", text)).slides.map { |slide| slide.html.scan("<img").size }).to eq([1, 1])
    ["- <QRCode data=\"a\"/>", '<QRCode :data="link"/>'].each { |other| expect(convert("# Links\n\n#{other}")).to include("<QRCode") }
  end

  it "shows the parts of v-click in steps" do
    steps = slides("# Plan\n\n<v-click>\n\nFirst\n\n</v-click>\n\n<div v-click class=\"mt-4\">\n  Second\n</div>\n\n<p v-after>Third</p>").first
    expect(steps).to eq("# Plan\n\n+++\n\n# Plan\n\nFirst\n\n+++\n\n# Plan\n\nFirst\n\nSecond\n\nThird")
    expect(slides("# Plan\n\n<v-clicks>\n\n- a\n  - b\n- c\n\n</v-clicks>")).to eq(["<!-- {\"reveal\":true} -->\n# Plan\n\n- a\n  - b\n- c"])
    expect(slides("# Plan\n\n- x\n\n<v-clicks>\n\nOne\n\nTwo\n\n</v-clicks>").first.scan("+++").size).to eq(2)
    expect(slides("# Plan\n\n<ul>\n  <li v-click>a</li>\n  <li v-click>b</li>\n</ul>\n<img v-click src=\"/a.png\">").first.split("\n\n+++\n\n")).to eq(
      ["# Plan", "# Plan\n\n- a", "# Plan\n\n- a\n- b", "# Plan\n\n- a\n- b\n\n![](public/a.png)"]
    )
    expect(slides("# Plan\n\nSome <span v-click>words</span>")).to eq(["# Plan\n\nSome words"])
  end

  it "keeps the text whole after a list inside other tags" do
    text = "# A long title here\n\n<div>\n<div>\n\n<v-clicks>\n\n- one\n\n</v-clicks>\n\n</div>\nThis sentence is longer than the title.\n</div>\n"
    expect(slides(text).first).to end_with("- one\n\nThis sentence is longer than the title.")
  end

  it "keeps the photo of a layout from a theme" do
    slide = ->(settings) { slides("# A\n\n---\n#{settings}\nimage: a/b.png\n---\n\n# B\n\nText\n").last }
    expect(slide.call("layout: intro-image")).to start_with('<!-- {"background":"a/b.png"} -->')
    expect(slide.call("layout: intro-image\nbackground: a/c.png")).to start_with('<!-- {"background":"a/c.png"} -->')
    expect(slide.call("layout: one-half-img")).to match(/"layout":"columns".*\{slot=left\}\nText.*\{slot=right\}\n!\[\]\(a\/b.png\)/m)
  end

  it "follows the positions of clicks" do
    shown = lambda do |*tags|
      text = tags.each_with_index.map { |tag, i| tag.include?("%") ? tag.sub("%", "\n\n- P#{i}\n- Q#{i}\n\n") : "<div #{tag}>P#{i}</div>" }.join("\n\n")
      slides("# A\n\n#{text}\n").first.split("\n\n+++\n\n").map { |step| step.scan(/[PQ]\d/).join }
    end
    expect(shown.call('v-click="99999999"', 'v-click="1"')).to eq(["", "P1", "P0P1"])
    expect(shown.call("v-click", "v-click=\"'+2'\"", "v-after")).to eq(["", "P0", "P0P1P2"])
    expect(shown.call('v-click="[1,2]"', "v-click.hide=\"1\"", "v-click.fade")).to eq(["P1", "P0P2", "P2"])
    expect(shown.call("v-click", "<v-click hide>%</v-click>")).to eq(["P1Q1", "P0P1Q1", "P0"])
    expect(shown.call('<v-clicks at="2">%</v-clicks>', "v-click")).to eq(["", "P1", "P0P1", "P0Q0P1"])
    expect(shown.call("v-after.hide", "v-click", "v-click")).to eq(["P0", "P1", "P1P2"])
    expect(shown.call('v-click="[3,1]"', "v-click")).to eq(["", "P1", "P0P1", "P1"])
    expect(shown.call('v-click="0"', 'v-click.hide="0"', 'v-click="[0,1]"')).to eq(["P1P2", "P0"])
  end

  it "reads an image path that starts with a colon" do
    expect(slides("---\nlayout: image\nimage: :a/b.png\n---\n\n# A\n").join).to include("a/b.png")
  end

  it "puts the lines of code in the order of the clicks" do
    code = ->(info) { "```js #{info}\na\nb\n```" }
    shown = ->(*parts) { slides("# A\n\n#{parts.join("\n\n")}\n").first.split("\n\n+++\n\n").map { |step| step.scan(/P\d|(?<=focus=)[^}]+/).join(" ") } }
    first, last = %w[P1 P2].map { |text| "<div v-click>#{text}</div>" }
    expect(shown.call(code.call("{1|2|all}"))).to eq(["1|2|all"])
    expect(shown.call(first, code.call("{1|2|all}"), last)).to eq(["1", "P1 1|2|all", "P1 all P2"])
    expect(shown.call(first, code.call("{hide|1|2}{at:'+2'}"), last)).to eq(["", "P1", "P1 1|2", "P1 2 P2"])
    expect(shown.call(first, code.call("{1|2}{at:1}"), last)).to eq(["1", "P1 2", "P1 2 P2"])
    write("a.rb", "1\n2\n3\n")
    expect(shown.call("<<< @/a.rb {|1|2-}")).to eq(["all|1|2-3"])
    expect(shown.call("<v-clicks>\n\n- P1\n\n#{code.call('{|2-}')}\n\n- P2\n\n</v-clicks>")).to eq(["", "P1", "P1 all|2-2", "P1 2-2 P2"])
  end

  it "shows the template of v-switch that belongs to each click" do
    switch = ->(*names) { "<v-switch>\n#{names.map { |name| "<template ##{name}>\n\nShow #{name}\n\n</template>" }.join("\n\n")}\n</v-switch>" }
    shown = ->(text) { slides("# A\n\n#{text}\n").first.split("\n\n+++\n\n").map { |step| step.scan(/Show [\d-]+|End/).join(",") } }
    expect(shown.call(switch.call("1", "2", "5-7"))).to eq(["", "Show 1", "Show 2", "Show 5-7"])
    expect(shown.call("#{switch.call('0', '1')}\n\n<v-click>\n\nEnd\n\n</v-click>")).to eq(["Show 0", "Show 1", "End"])
    expect(shown.call("#{switch.call('0', '1-')}\n\n<v-click>\n\nEnd\n\n</v-click>")).to eq(["Show 0", "Show 1-", "Show 1-,End"])
    expect(slides("# A\n\n<v-switch>\n<p>B</p>\n</v-switch>\n").first).to include("<v-switch>")
  end

  it "keeps text in one place while code appears around it" do
    steps = slides("# A\n\n```rb\n1\n```\n\nText\n\n<v-click>\n\n```rb\n2\n```\n\n</v-click>").first
    expect(steps).not_to include("slot=below")
    expect(slides("# A\n\n```rb\n1\n```\n\nText").first).to end_with("::: {slot=below}\nText\n:::")
  end

  it "turns a magic move into steps with the same key" do
    text = slides("# Move\n\n````md magic-move {lines: true}\n```js {1|2} [a.js]\none\n```\n\n```js\ntwo\n```\n````").first
    expect(text).to eq("# Move\n\n```js {k=code title=\"a.js\"}\none\n```\n\n+++\n\n# Move\n\n```js {k=code}\ntwo\n```")
  end

  it "turns simple Mermaid flowcharts into the component and keeps the others" do
    rows = ->(code) { slides("## T\n\n```mermaid\n#{code}\n```").first[/^\| ---.*?\n(.*)\n:::/m, 1] }
    expect(slides("## T\n\n```mermaid {scale: 0.5}\ngraph TD\nA --> B\n```").first).to eq("## T\n\n::: {use=flowchart variant=down}\n| From | To | Label |\n| --- | --- | --- |\n| A | B |  |\n:::")
    {
      "graph LR;\nA[Text] --> B{Is it?}; B -->|One| C((Go))\nB -- two words --> D([End])" => "| Text | Is it? |  |\n| Is it? | Go | One |\n| Is it? | End | two words |",
      "flowchart\n%% note\nA[\"a | b<br/>c\"]:::x -.-> B & C\nclassDef x fill:#fff\nstyle B fill:#fff" => "| a \\| b<br>c | B |  |\n| a \\| b<br>c | C |  |",
      "%%{init: {\n  'flowchart': {'curve': 'linear'}\n}}%%\ngraph LR\nA --> B\n%% note }%%\nB --> C" => "| A | B |  |\n| B | C |  |",
      "graph TB\nA ==> B <--> C" => "| A | B |  |\n| B | C |  |\n| C | B |  |",
      "graph LR\nsubgraph one [\"First, part\"]\ndirection TB\nA[1. Go]\nend\nsubgraph Second part\nA --> B\nend" =>
        "| 1. Go | B |  |\n\n- First, part\n  - 1\\. Go\n- Second part\n  - B"
    }.each { |code, table| expect(rows.call(code)).to eq(table), code }
    ["graph LR\nsubgraph S\nA --> B\nsubgraph T\nB --> C\nend\nend", "graph LR\nsubgraph S [ ]\nA --> B\nend", "graph LR\nsubgraph S\nA --> B\nend\nC --> S", "graph LR\nsubgraph S\nA --> B", "graph LR\nA --- B", "graph LR\nA[x] --> B[x]", "graph LR\nA --> B\nC",
     "graph LR\nA --> B[<b>x</b>]", "graph RL\nA --> B"].each { |code| expect(slides("## T\n\n```mermaid\n#{code}\n```").first).to eq("## T\n\n```mermaid\n#{code}\n```"), code }
    steps = slides("## T\n\n<v-clicks>\n\n- a\n\n```mermaid\ngraph LR\nA --> B\n```\n\nText\n\n</v-clicks>").first.split("\n\n+++\n\n")
    expect(steps.map { |step| step.scan(/^:::/).size }).to eq([0, 0, 2, 2])
  end

  it "turns Mermaid state diagrams and pie charts into components and keeps the others" do
    {
      "stateDiagram-v2\ndirection TB\nstate \"Long<br/>name\" as L\nW : Waits | here\n[*] --> L\nL --> W : a: b\nW --> [*]\nclassDef x fill:#fff" =>
        "::: {use=flowchart variant=down}\n| From | To | Label |\n| --- | --- | --- |\n| ● | Long<br>name |  |\n| Long<br>name | Waits \\| here | a: b |\n| Waits \\| here | ◉ |  |\n:::",
      "stateDiagram\nA --> A : retry" => "::: {use=flowchart}\n| From | To | Label |\n| --- | --- | --- |\n| A | A | retry |\n:::",
      "stateDiagram\nA --> B" => "::: {use=flowchart}\n| From | To | Label |\n| --- | --- | --- |\n| A | B |  |\n:::",
      "pie showData title Pets\n\"Dogs\" : 3\n\"Cats\": 1.5" => "::: {use=breakdown}\n| Pets | |\n| --- | --- |\n| Dogs | 3 |\n| Cats | 1.5 |\n:::",
      "pie\ntitle Pets\n\"Dogs\" : 3" => "::: {use=breakdown}\n| Pets | |\n| --- | --- |\n| Dogs | 3 |\n:::"
    }.each do |code, component|
      expect(slides("## T\n\n```mermaid\n#{code}\n```").first).to eq("## T\n\n#{component}"), code
      expect(Suada.diagnostics(write("deck.md", "# T\n\n#{component}\n"))).to be_empty
    end
    ["stateDiagram-v2\nstate A {\nB --> C\n}", "stateDiagram-v2\n", "pie\nDogs : 3", "pie title X"].each do |code|
      expect(slides("## T\n\n```mermaid\n#{code}\n```").first).to eq("## T\n\n```mermaid\n#{code}\n```"), code
    end
  end

  it "turns Mermaid mind maps into trees" do
    code = "mindmap\n  root((Map))\n    Origins\n      Long<br/>history\n      ::icon(fa fa-book)\n          id[1. Deep]\n    b)Cloud(\n    :::urgent\n    \"`# Quoted`\"\n"
    tree = slides("## T\n\n```mermaid\n#{code}```").first
    expect(tree).to eq("## T\n\n::: {use=tree variant=right}\n- Map\n  - Origins\n    - Long<br>history\n      - 1\\. Deep\n  - Cloud\n  - \\# Quoted\n:::")
    expect(Suada.diagnostics(write("deck.md", tree))).to be_empty
    ["mindmap\nA\nB", "mindmap\nA\n  <b>x</b>", "mindmap\n"].each { |other| expect(slides("## T\n\n```mermaid\n#{other}\n```").first).to include("```mermaid\nmindmap") }
  end

  it "turns simple Mermaid sequence diagrams into the component and keeps the others" do
    lines = "::: {use=sequence}\n| From | To | Message | Line |\n| --- | --- | --- | --- |\n"
    head = "::: {use=sequence}\n| From | To | Message |\n| --- | --- | --- |\n"
    {
      "Alice->John: Hello, how are you?\n  Note over Alice,John: A typical interaction" => "| Alice | John | Hello, how are you? |\n:::\n\nA typical interaction",
      "autonumber\nactor U as User\nparticipant A as API<br/>(v2)\nU->>+A: Get: a | b\nNote right of A: Slow\nA-->>-U: OK\nNote over U: Done" =>
        "| User | API (v2) | Get: a \\| b |  |\n| API (v2) | User | OK | reply |\n:::\n\n- Slow\n- Done",
      "A->>A: x\nA->>B: y" => "| A | A | x |\n| A | B | y |\n:::",
      "participant B as Two\nA->>B: x" => "| A | Two | x |\n:::",
      "web-app-)db: Save: \"a\"\nactivate db\ndb--xweb-app: Failed" => "| web-app | db | Save: \"a\" |  |\n| db | web-app | Failed | reply |\n:::",
      "A->>B: x\nB-->>B: y" => "| A | B | x |\n| B | B | y |\n:::"
    }.each { |code, table| expect(slides("## T\n\n```mermaid\nsequenceDiagram\n#{code}\n```").first).to eq("## T\n\n#{table.include?('reply') ? lines : head}#{table}"), code }
    ["A->>A: x", "loop Daily\nA->>B: x\nend", "participant C\nA->>B: x", "A->>B: <b>x</b>", "A<<->>B: x", "A->>B:"].each do |code|
      expect(slides("## T\n\n```mermaid\nsequenceDiagram\n#{code}\n```").first).to eq("## T\n\n```mermaid\nsequenceDiagram\n#{code}\n```"), code
    end
  end

  it "converts the options of code blocks" do
    {
      "ts {2|3-4,6|all}" => "ts {focus=2|3-4,6|all}", "ts {*|1} {lines:true, startLine:5}" => "ts {focus=all|1 lines}", "ts {0|1}" => "ts {focus=all|1}",
      "ts {2-9|7|1,8}" => "ts {focus=2-6|all|1}",
      "ts [a.ts] {all}" => 'ts {title="a.ts"}', "ts twoslash" => "ts", "ts {monaco-run}" => "ts", "mermaid {scale: 0.8}" => "mermaid"
    }.each { |before, after| expect(slides("# A\n\n```#{before}\n#{"x\n" * 6}```").first).to include("```#{after}\n#{"x\n" * 6}```"), before }
  end

  it "replaces HTML that Markdown can express and leaves the rest for check" do
    {
      "<h2>A</h2>\n<p>Text <b>bold</b><br><ins>next</ins></p>" => "## A\n\nText **bold**<br>next", "<ul>\n  <li>a</li>\n  <li><a href=\"https://example.com\">b</a></li>\n</ul>" => "- a\n- [b](https://example.com)",
      "<ruby>漢<rp>（</rp><rt>かん</rt><rp>）</rp></ruby>字" => "<ruby>漢<rt>かん</rt></ruby>字",
      "**<mdi-check /> Done**" => "**Done**", "- <LogosChrome/> **A** <s>old</s>" => "- **A** ~~old~~", "**A** <mdi-a /> **B <mdi-b />**" => "**A** **B**", "<Phase/>" => "<Phase/>", "<IcOutlineAndroid/> A <CibSocketIo/>" => "A", "<Icons/>" => "<Icons/>", "<ruby>漢<rt>かん</rt></ruby>" => "<ruby>漢<rt>かん</rt></ruby>", "Text\n\n<br>\n\nMore<br/>\nEnd<br/>" => "Text\n\nMore<br>\nEnd", "A <kbd class=\"x\">B</kbd> [c](https://example.com){.d}" => "A <kbd>B</kbd> [c](https://example.com)",
      '<Youtube id="x" />' => "[YouTube](https://www.youtube.com/watch?v=x)", '<video src="/a.mp4" controls></video>' => "![Video](public/a.mp4)", "<img :src=\"'/a.png'\" />" => "![](public/a.png)",
      "`<div>` and `$x` <https://example.com>" => "`<div>` and `$x` <https://example.com>", "<style>\n.a { color: red }\n</style>\nText" => "Text", "$$ {1|2}\nx\n$$" => "$$\nx\n$$",
      "- a\n\n<div>\n\n    - b\n      - c\n\n</div>" => "- a\n\n- b\n  - c", "<Counter :count=\"1\" />" => "<Counter :count=\"1\" />"
    }.each { |before, after| expect(slides("## T\n\n#{before}").first).to eq("## T\n\n#{after}"), before }
  end

  it "converts the layouts" do
    {
      "layout: image-right\nimage: /a.png" => "<!-- {\"layout\":\"columns\"} -->\n# A\n\n::: {slot=left}\nText\n:::\n\n::: {slot=right}\n![](public/a.png)\n:::",
      "layout: image\nimage: https://example.com/a.png" => "<!-- {\"background\":\"https://example.com/a.png\"} -->\n# A\n\nText", "layout: section\nbackground: '#123456'" => "<!-- {\"layout\":\"center\",\"background\":\"#123456\"} -->\n# A\n\nText",
      "layout: default\nbackground: linear-gradient(red, blue)" => "# A\n\nText", "layout: iframe\nurl: https://example.com" => "# A\n\nText\n\n[https://example.com](https://example.com)"
    }.each { |meta, after| expect(convert("# Cover\n\n---\n#{meta}\n---\n\n# A\n\nText").split("\n---\n\n").last.strip).to eq(after), meta }
    expect(convert("---\ndefaults:\n  layout: center\n---\n\n# A\n\n---\n\n# B").scan('"layout":"center"').size).to eq(2)
    expect(slides("Text only").first).to start_with('<!-- {"layout":"untitled"} -->')
    columns = convert("# Cover\n\n---\nlayout: two-cols-header\n---\n\n# A\n\n::left::\n\nL\n\n::right::\n\n<Chart />")
    expect(columns).to end_with("# A\n\n::: {slot=left}\nL\n:::\n\n::: {slot=right}\n<Chart />\n\n:::\n")
    expect(Suada.diagnostics(write("deck.md", columns)).map(&:message)).to eq(["raw HTML is not allowed: <Chart>"])
    expect(slides("# A\n\n![](a.png)\n\nText\n<Chart />").first).to end_with("::: {slot=below}\nText\n<Chart />\n\n:::")
  end

  it "lists the headings in place of a table of contents" do
    deck = "---\nhideInToc: true\n---\n\n# Cover\n\n---\n\n%s\n\n---\n\n# One <mdi-star />\n\n---\n\n## Two[^a]\n\n[^a]: B\n\n---\ntitle: <mdi-a /> Named\nlevel: 3\n---\n\nText\n\n---\nhide: true\n---\n\n# Hidden\n\n---\n\n# One\n"
    list = ->(tag) { convert(format(deck, tag)).split("\n---\n\n")[2].strip.delete_prefix("<!-- {\"layout\":\"untitled\"} -->\n") }
    expect(list["<Toc />"]).to eq("- One\n  - Two\n    - Named")
    expect(list['<Toc text-sm minDepth="2" :maxDepth="2"></Toc>']).to eq("- Two")
    expect(convert("# A\n\n---\nlevel: true\n---\n\n# B\n\n---\n\n<Toc />\n")).to include("- A\n- B")
    expect(list["```html\n<Toc />\n```"]).to eq("```html\n<Toc />\n```")
  end

  it "imports only the slides that src names and explains a missing file" do
    write("pages/a.md", "# One\n\n---\n\n# Two\n\n---\n\n# Three\n\n---\nsrc: a.md\n---\n")
    expect(convert("---\nsrc: ./pages/a.md#1,3\n---\n").scan(/^# .*/)).to eq(["# One", "# Three"])
    ["./pages/b.md", "../talk.md", "./pages/a.md"].each do |src|
      expect { convert("---\nsrc: #{src}\n---\n") }.to raise_error(Suada::BuildError, /cannot import slides/), src
    end
  end

  it "runs from the command line" do
    path = write("talk.md", "# A")
    out = File.join(@dir, "deck.md")
    expect { expect(Suada::CLI.start(["migrate", path, "--from", "slidev", "-o", out])).to eq(0) }.to output(/migrated/).to_stdout
    expect(File.read(out)).to eq("---\ntheme: light\n---\n\n<!-- {\"layout\":\"center\"} -->\n# A\n")
  end
end
