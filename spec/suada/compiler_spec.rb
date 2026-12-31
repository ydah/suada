# frozen_string_literal: true

require "tmpdir"
require "fileutils"
require "suada"

RSpec.describe Suada::Pipeline do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      example.run
    end
  end

  def write(path, content)
    path = File.join(@dir, path)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, content)
    path
  end

  def compile(markdown)
    Suada::Pipeline.compile(write("deck.md", markdown))
  end

  def layout(name, *slots)
    html = slots.map do |slot, accepts, arity|
      %(<slot name="#{slot}" accepts="#{accepts}" arity="#{arity}"></slot>)
    end
    write("layouts/#{name}.html", %(<section class="custom">\n#{html.join("\n")}\n</section>))
  end

  it "suggests the layout or setting that another name stands for" do
    { '{"layout":"two-columns"}' => "did you mean 'columns'? choose one of: default", '{"layout":"Center"}' => "did you mean 'center'? choose", '{"layout":"grid"}' => "choose one of: default",
      '{"class":"lead"}' => 'set a layout, such as "layout":"center"', '{"id":"a"}' => "did you mean 'key'?" }.each do |settings, help|
      expect { compile("<!-- #{settings} -->\n# T\n") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to start_with(help) }
    end
  end

  it "explains a heading without a normal space after its sign" do
    { "#A\n" => "write # with a normal space after it", "＃ A\n" => "write # with a normal space after it", "#\u3000A\n" => "write # with a normal space after it", "A\n" => "add a heading for the title slot" }.each do |text, help|
      expect { compile(text) }.to raise_error(Suada::BuildError) { |error| expect(error.help).to start_with(help) }
    end
  end

  it "shows a file name that follows the language of a code block" do
    code = ->(info) { Nokogiri::HTML5.fragment(compile("# A\n\n```#{info}\nx = 1\n```\n").slides.first.html).css(".suada-code-title, pre code").map { |node| node["class"][/language-\S+/] || node.text } }
    { "ruby:lib/app.rb" => %w[lib/app.rb language-ruby], "ruby:app.rb {focus=1}" => %w[app.rb language-ruby], 'ruby:a.rb {title="b.rb"}' => %w[b.rb language-ruby], "ruby" => %w[language-ruby] }.each do |info, shown|
      expect(code.call(info)).to eq(shown)
    end
    { "diff ruby" => "write ruby {diff}", "diff ruby:app.rb" => 'write ruby {diff title="app.rb"}' }.each do |info, help|
      expect { code.call(info) }.to raise_error(Suada::BuildError) { |error| expect(error.help).to eq(help) }
    end
    expect(code.call('ruby {diff title="app.rb"}').first).to eq("app.rb")
  end

  it "names the formats of images and a similar file next to a missing one" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "talk.md")
      Dir.mkdir(File.join(dir, "pics"))
      ["photo.heic", "chart.jpeg", "pics/my view.png", "pics/chart.txt"].each { |name| File.write(File.join(dir, name), "x") }
      { "photo.heic" => "save it in one of these formats: .png,", "chart.jpg" => "did you mean 'chart.jpeg'?", "pics/my-view.png" => "did you mean 'my%20view.png'?",
        "pics/chart.png" => "use a", "~nobody/chart.jpg" => "use a", "../chart.jpg" => "use a" }.each do |src, help|
        File.write(path, "# A\n\n![x](#{src})\n")
        expect { Suada.compile(path) }.to raise_error(Suada::BuildError) { |error| expect(error.help).to start_with(help) }
      end
    end
  end

  it "reports an image path with a null byte" do
    expect { compile("# A\n\n![x](a\0.png)\n") }.to raise_error(Suada::BuildError, /No such file/) { |error| expect(error.line).to eq(3) }
  end

  it "stops at the first error and reports the slide of a reserved marker like the diagnostics pass" do
    path = write("deck.md", "# One\n\n---\n\n# Two \u{F0003}\n\n---\n\n# Two\n")
    expect { Suada::Pipeline.compile(path) }.to raise_error(Suada::BuildError, /reserved motion marker/) do |error|
      expect(error).not_to be_a(Suada::BuildErrors)
      expect([error.line, error.slide_number]).to eq([5, 2])
    end
    expect(Suada.diagnostics(path).map { |error| [error.line, error.slide_number] }).to eq([[5, 2]])
  end

  it "lists empty slots in layout order when a slot is explicitly cleared" do
    layout("talk", %w[title inline 1], %w[body blocks 0..*], %w[code code 0..1])
    deck = compile("# Order\n\n::: {slot=code}\n:::\n")
    root = Nokogiri::HTML5.fragment(deck.slides.first.html).at_css("section")

    expect(root["data-empty-slots"]).to eq("body code")
  end

  it "keeps layout templates passive even when active HTML comes from a partial" do
    write("layouts/talk.html", <<~HTML)
      <section><slot name="title" accepts="inline" arity="1"></slot>
      <suada-include src="partial/body.html"></suada-include></section>
    HTML
    ['<script>console.log("layout")</script>', '<p onclick="console.log(1)">Click</p>',
     '<pre data-ruby-worker="worker.js">example</pre>'].each do |html|
      write("layouts/partial/body.html", html)
      expect { compile("# Layout") }.to raise_error(Suada::BuildError, /layout contains active HTML/)
    end
  end

  it "retains matching text graphemes across a staggered step with per-element exits" do
    deck = compile("# [👩‍💻*ab*]{k=t morph=text out=sink}\n+++ {stagger=40}\n# [👩‍💻*xb*]{k=t morph=text}")
    first, last = Nokogiri::HTML5.fragment(deck.slides.first.html).css("section").to_a
    expect(last["data-stagger"]).to eq("40")
    expect(first.at_css("[data-k=t]")["data-out"]).to eq("sink")
    before, after = [first, last].map { |root| root.css("[data-k=t] .suada-g").to_h { |g| [g.text, g["data-k"]] } }
    expect(before.keys).to eq(["👩‍💻", "a", "b"])
    expect(after.keys).to eq(["👩‍💻", "x", "b"])
    expect(after.values_at("👩‍💻", "b")).to eq(before.values_at("👩‍💻", "b"))
    expect(last.at_css("em .suada-g").text).to eq("x")
  end

  it "keeps nested text morphs independently keyed and a cluster whole across formatting" do
    md = "# [a[bc]{k=inner morph=text}d]{k=outer morph=text}\n" \
         "+++\n# [a[xbc]{k=inner morph=text}d]{k=outer morph=text}\n" \
         "+++\n# [*a*&#x301;b]{k=accent morph=text}"
    a, b, c = Nokogiri::HTML5.fragment(compile(md).slides.first.html).css("section").to_a
    before, after = [a, b].map { |root| root.css(".suada-g").to_h { |g| [g.text, g["data-k"]] } }
    expect(before.keys).to eq(%w[a b c d])
    expect(after.slice(*before.keys)).to eq(before)
    expect(c.css(".suada-g").map(&:text)).to eq(["a\u0301", "b"])
    reading = Nokogiri::HTML5.fragment(compile("# [<ruby>漢<rt>かん</rt></ruby>字]{k=a morph=text}").slides.first.html)
    expect([reading.css(".suada-g").map(&:text), reading.css("rp").map(&:inner_html)]).to eq([%w[漢 か ん 字], %w[（ ）]])
  end

  it "renders headings, external links, language markup, and the original layout classes" do
    layout("talk", %w[title inline 1], %w[body blocks 0..*], %w[code code 0..1], %w[photo image 0..1])
    deck = compile("# A *title*\n\n[link](https://example.org) [local](readme.html)\n\n```ruby\nputs 1\n```\n")
    root = Nokogiri::HTML5.fragment(deck.slides.first.html).at_css("section")
    expect(root["class"].split).to contain_exactly("custom", "suada-slide")
    expect(root["data-empty-slots"]).to eq("photo")
    expect(root.at_css("slot")).to be_nil
    expect(root.at_css(".slot-title em").text).to eq("title")
    expect(root.at_css(".highlight span")).not_to be_nil
    expect(root.at_css('a[href^="https"]').to_h).to include("rel" => "noopener", "target" => "_blank")
    expect(root.at_css('a[href$=".html"]')["target"]).to be_nil
    expect(deck.slides.first.title).to eq("A title")
  end

  it "crosses out text between two tildes and keeps a single one as a sign" do
    text = "10~20分、30~**40**分と~~5~6分~~"
    html = compile("# A\n\n#{text}[^1]\n\n- #{text}\n\n[^1]: #{text}\n").slides.first.html
    parts = Nokogiri::HTML5.fragment(html).css("p, li").reject { |node| node.at_css("p") }
    expect(parts.map { |node| [node.text[/\A.*6分/], node.css("del").map(&:text)] }).to eq([["10~20分、30~40分と5~6分", ["5~6分"]]] * 3)
    bold = Nokogiri::HTML5.fragment(compile("# A\n\n10~20分、**30~40人** a==1 **b==2**\n").slides.first.html).at_css("p")
    expect([bold.text, bold.css("strong").map(&:text)]).to eq(["10~20分、30~40人 a==1 b==2", %w[30~40人 b==2]])
    expect(Suada::Manifest.note_markup(compile("# A\n\n<!-- 1~2 3~4 -->\n").slides.first.speaker_notes)).to include("1~2 3~4")
  end

  it "keeps == between words as a sign and highlights a phrase" do
    html = compile("# A\n\nif a==1 and **b**, c==2 は==重要==です ==key==\n").slides.first.html
    text = Nokogiri::HTML5.fragment(html).at_css("p")
    expect([text.text, text.css("mark").map(&:text)]).to eq(["if a==1 and b, c==2 は重要です key", %w[重要 key]])
  end

  it "lets an address in a table break at its slashes and leaves other links alone" do
    links = Nokogiri::HTML5.fragment(compile("# A\n\nhttps://a.jp/b/c\n\n| A | B |\n|---|---|\n| https://a.jp/b/c?d=1&e=/ | [a/b](https://a.jp/b) |\n").slides.first.html).css("a")
    expect(links.map(&:inner_html)).to eq(["https://a.jp/b/c", "https://a.jp/<wbr>b/<wbr>c<wbr>?d=1<wbr>&amp;e=/", "a/b"])
    expect(links[1].text).to eq(links[1]["href"])
  end

  it "shows several code blocks in the default layout, and replaces them together in a step" do
    steps = compile("# A\n\n```ruby\n1\n```\n\n```ruby\n2\n```\n\n+++ {carry}\n\n```ruby\n3\n```\n").slides.first.steps
    expect(steps.map { |step| Nokogiri::HTML5.fragment(step.html).css("pre").map { |node| node.text.strip } }).to eq([%w[1 2], %w[3]])
  end

  it "puts a group below the code, and leaves slides without one unchanged" do
    code = "```ruby\n1\n```\n"
    %w[default center untitled].each do |name|
      heading = name == "untitled" ? "" : "# A\n\n"
      settings = name == "default" ? "" : %(<!-- {"layout":"#{name}"} -->\n)
      plain, below = ["Later", "::: {slot=below}\nLater\n:::"].map { |text| compile("#{settings}#{heading}First\n\n#{code}\n#{text}\n").slides.first.html }
      expect(Nokogiri::HTML5.fragment(below).css("p, pre").map { |node| node.text.strip }).to eq(%w[First 1 Later]), name
      expect(Nokogiri::HTML5.fragment(plain).css("p, pre").map { |node| node.text.strip }).to eq(%w[First Later 1]), name
      expect(plain).not_to include("slot-below")
    end
  end

  it "shows everything in the order of the Markdown in the stack layout" do
    File.write(File.join(@dir, "a.svg"), '<svg xmlns="http://www.w3.org/2000/svg" width="4" height="4"></svg>')
    slide = compile(%(<!-- {"layout":"stack"} -->\nOne\n\n```ruby\n2\n```\n\nThree[^a]\n\n![4](a.svg)\n\n- 5\n\n# Title\n\n[^a]: Note\n)).slides.first
    root = Nokogiri::HTML5.fragment(slide.html)
    expect(root.at_css(".slot-content").element_children.map(&:name)).to eq(%w[p pre p img ul])
    expect([slide.title, root.css(".slot-footnotes li").size]).to eq(["Title", 1])
    layout("own", ["title", "inline", "1"], ["code", "code", "0..*"], ["content", "blocks code", "0..*"])
    root = Nokogiri::HTML5.fragment(compile(%(<!-- {"layout":"own"} -->\n# A\n\n```ruby\n1\n```\n\nB\n)).slides.first.html)
    expect(root.css("pre.slot-code, .slot-content p").map { |node| node.text.strip }).to eq(%w[1 B])
    layout("page", ["title", "inline", "1"], ["body", "blocks", "0..*"], ["code", "code", "0..*"])
    expect(compile("# A\n\n```ruby\n1\n```\n\nB\n").slides.first.layout).to eq("page")
  end

  it "offers a layout without a title only to slides that name it" do
    deck = compile(%(<!-- {"layout":"untitled"} -->\n```ruby\n1\n```\n\n```ruby\n2\n```\n\n---\n\n# Second\n\nText\n))
    expect(deck.slides.map { |slide| [slide.layout, slide.title] }).to eq([["untitled", ""], %w[default Second]])
    expect([deck.title, Suada::Manifest.for(deck).fetch(:title)]).to eq(%w[Second Second])
    expect { compile("Text only\n") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to include('{"layout":"untitled"}') }

    layout("cover", %w[body blocks 1])
    layout("page", %w[title inline 1], %w[body blocks 0..*])
    deck = compile(%(Cover\n\n---\n\n<!-- {"layout":"untitled"} -->\nOther\n))
    expect(deck.slides.map(&:layout)).to eq(%w[cover untitled])
    layout("untitled", %w[body blocks 1])
    expect(compile(%(<!-- {"layout":"untitled"} -->\nMine\n)).slides.first.html).not_to include("suada-fit")
  end

  it "reveals list items in the same steps as a slide written by hand" do
    html = ->(markdown) { compile(markdown).slides.first.steps.map { |step| step.html.gsub(/ data-suada-line="\d+"/, "") } }
    lists = ["- one\n", "- one\n- two\n  - deep\n", "- one\n- two\n  - deep\n- three\n\nafter\n"]
    written = lists.map { |list| "# T\n\nintro\n\n#{list}\n```\n1\n```\n" }
    expect(html.call("<!-- {\"key\":\"t\",\"reveal\":true} -->\n#{written.last}")).to eq(html.call("<!-- {\"key\":\"t\"} -->\n#{written.join("\n+++\n\n")}"))
  end

  it "walks through code in the same steps as a slide written by hand" do
    html = ->(markdown) { compile(markdown).slides.first.steps.map { |step| step.html.gsub(/ data-suada-line="\d+"/, "") } }
    code = ->(focus) { "```ruby {k=c lines focus=#{focus}}\na = 1\nb = 2\nputs a\n```\n" }
    written = ["1", "2-3", "all"].map { |focus| "# T\n\n#{code.call(focus)}" }
    expect(html.call("# T\n\n#{code.call('1|2-3|all')}")).to eq(html.call(written.join("\n+++\n\n")))
    dimmed = Nokogiri::HTML5.fragment(html.call(written.last).first).css(".suada-code-line").map { |line| line.key?("data-dim") }
    expect(dimmed).to eq([false, false, false])

    after = "\n+++ {carry}\n\ndone\n"
    expect(html.call("# T\n\n#{code.call('1|2')}#{after}")).to eq(html.call("# T\n\n#{code.call('1')}\n+++\n\n# T\n\n#{code.call('2')}#{after}"))
    lists = ["- one\n", "- one\n- two\n"].zip(%w[1 2]).map { |list, focus| "# T\n\n#{list}\n#{code.call(focus)}" }
    expect(html.call("<!-- {\"key\":\"t\",\"reveal\":true} -->\n# T\n\n- one\n- two\n\n#{code.call('1|2')}")).to eq(html.call("<!-- {\"key\":\"t\"} -->\n#{lists.join("\n+++\n\n")}"))
    ["1||2", "1|9", "1|"].each { |focus| expect { compile("# T\n\n#{code.call(focus)}") }.to raise_error(Suada::BuildError, /invalid focus range/) }
  end

  it "reveals lists slot by slot and keeps notes, names and callouts on their steps" do
    settings = '"reveal":true,"layout":"columns","first_step":"start"'
    slide = compile(<<~MARKDOWN).slides.first
      <!-- {#{settings}} -->
      # T

      ::: {slot=left}
      - a
      - b [key]{k=b}
      :::

      ::: {slot=right}
      1. x
      2. y
      :::

      ::: {call=b}
      look
      :::

      +++ {carry auto=500}

      <!-- second -->

      ::: {slot=right}
      end
      :::
    MARKDOWN
    texts = slide.steps.map { |step| Nokogiri::HTML5.fragment(step.html).text.split.join(" ") }
    expect(texts).to eq(["T a", "T a b key", "T a b key x", "T a b key x y look", "T a b key end"])
    expect(slide.steps.map(&:auto)).to eq([nil, nil, nil, nil, 500])
    expect(slide.speaker_notes.map { |note| [note.step, note.text] }).to eq([[5, "second"]])
    expect { compile("<!-- {\"reveal\":true} -->\n# T\n\n#{"- a\n" * 201}") }.to raise_error(Suada::BuildError, /slide exceeds 200 steps/)
  end

  it "shows terms with their definitions and reveals them one term at a time" do
    slide = compile(<<~MARKDOWN).slides.first
      <!-- {"reveal":true} -->
      # T

      Latency
      : Time to the [first]{mark=a} byte

      用語

      : 一つめの
        意味
      : 二つめ
    MARKDOWN
    lists = slide.steps.map { |step| Nokogiri::HTML5.fragment(step.html).css(".slot-body > dl > *").map { |node| [node.name, node.text.strip] } }
    first = [%w[dt Latency], ["dd", "Time to the first byte"]]
    expect(lists).to eq([first, first + [%w[dt 用語], %w[dd 一つめの意味], %w[dd 二つめ]]])
  end

  it "joins wrapped lines between Chinese or Japanese characters without a space" do
    body = ->(markdown, head = "") { Nokogiri::HTML5.fragment(compile("#{head}# A\n\n#{markdown}\n").slides.first.html).at_css(".slot-body").text.strip }
    expect(body.call("途中で\n改行、**強調**\n[鍵]{k=a}\nと`語`\n「続き」")).to eq("途中で改行、強調鍵と語「続き」")
    expect(body.call("> 引用\n> 続き")).to eq("引用続き")
    expect(body.call("日本語\nRuby\n日本語\n한국어\n한국어")).to eq("日本語\nRuby\n日本語\n한국어\n한국어")
    expect(body.call("- 項目\n\n  ```text\n  日本\n  語\n  ```")).to end_with("日本\n語")
    expect(body.call("一行目\n二行目", "---\nbreaks: true\n---\n")).to eq("一行目\n二行目")
  end

  it "keeps words whole in a side column when the table has room for them" do
    whole = lambda do |*rows, layout: "columns"|
      lines = [rows.first, rows.first.map { "---" }, *rows.drop(1)].map { |row| "| #{row.join(" | ")} |\n" }.join
      body = layout == "columns" ? "::: {slot=left}\n#{lines}:::\n" : lines
      compile(%(<!-- {"layout":"#{layout}"} -->\n# A\n\n#{body})).slides.first.html.include?("suada-whole-words")
    end
    expect(whole.call(%w[Key Action], ["`Home`", "Go to the first slide in the deck"])).to be(true)
    expect(whole.call(%w[名前 説明], ["`none`", "スライドを切り替えるときの動きを付けない"])).to be(true)
    expect(whole.call(%w[名前 説明 既定値], ["`transition`", "スライドを切り替えるときの動き", "`none`"])).to be(false)
    expect(whole.call(%w[Key Action], ["Home", "https://example.com/a/very/long/address"])).to be(false)
    expect(whole.call(%w[Class Method Type Time], ["`Parser`", "`parse_segments`", "public", "12.5 ms"])).to be(false)
    expect(whole.call(%w[Key Action], %w[Home First], layout: "default")).to be(false)
  end

  it "keeps the shortest columns of a wide table on one line" do
    short = lambda do |*rows|
      lines = [rows.first, rows.first.map { "---" }, *rows.drop(1)].map { |row| "| #{row.join(" | ")} |\n" }.join
      table = Nokogiri::HTML5.fragment(compile("# A\n\n#{lines}").slides.first.html).at_css("table")
      table.css("tr").map { |row| row.element_children.map { |cell| cell["class"].to_s.delete_prefix("suada-") } }.uniq
    end
    action = "平日限定の回数券を 20 店舗で試し、結果を見て広げる"
    expect(short.call(%w[課題 打ち手 期限], ["客数の減少", action, "2 月末"])).to eq([["short", "", "short"]])
    expect(short.call(%w[課題 期限], ["客数の減少", "2 月末"])).to eq([["", ""]])
    expect(short.call(%w[項目 開始日 終了日 状態 備考], ["回数券の設計と印刷", "1 月 20 日", "2 月 1 日", "進行中", action])).to eq([["", "short-wide", "short-wide", "short", ""]])
    expect(short.call(%w[Date Method], ["12 Jan 2026", "`#{'long_name_' * 5}`"])).to eq([["", ""]])
  end

  it "keeps words whole in the tables of components in a side column" do
    slide = lambda do |name, *rows|
      lines = [rows.first, rows.first.map { "---" }, *rows.drop(1)].map { |row| "| #{row.join(" | ")} |\n" }.join
      Nokogiri::HTML5.fragment(compile(%(<!-- {"layout":"columns"} -->\n# A\n\n::: {slot=left}\n::: {use=#{name}}\n#{lines}:::\n:::\n)).slides.first.html).at_css("table")
    end
    expect(slide.call("breakdown", %w[Drink Share], ["Latte with a lot of extra milk", 70])["class"]).to eq("suada-whole-words")
    expect(slide.call("matrix", %w[Drink Milk Price], ["Green tea from the hills", "No", 3])["class"]).to eq("suada-whole-words")
    expect(slide.call("breakdown", %w[Address Share], ["https://example.com/a/long/address", 70])["class"]).to be_nil
  end

  it "centers slides that name the center layout" do
    deck = compile(%(<!-- {"layout":"center"} -->\n# Cover\n\nName\n\n---\n\n<!-- {"layout":"center"} -->\n> Quote\n\n---\n\n# Plain\n))
    expect(deck.slides.map(&:layout)).to eq(%w[center center default])
    roots = deck.slides.first(2).map { |slide| Nokogiri::HTML5.fragment(slide.html) }
    expect([roots[0].at_css("h1").text, roots[0].at_css(".slot-body p").text, roots[1].at_css("h1").text, roots[1].at_css("blockquote").text.strip]).to eq(["Cover", "Name", "", "Quote"])
    expect(deck.css).to include(".suada-center")
    expect(compile("# Plain\n").css).not_to include(".suada-center")
  end

  it "shares the room of the columns as the slide says" do
    slide = lambda do |widths, *names, settings: %("layout":"columns")|
      compile(%(<!-- {#{settings},"widths":#{widths.to_json}} -->\n# T\n\n#{names.map { |name| "::: {slot=#{name}}\n| Class | Method | Type |\n|---|---|---|\n| `Parser` | `parse_file` | public |\n:::\n" }.join("\n")}))
        .then { |deck| Nokogiri::HTML5.fragment(deck.slides.first.html).at_css("section") }
    end
    wide = slide.call("2:1", "left", "right")
    expect(wide["style"]).to eq("--suada-widths:minmax(0,2fr) minmax(0,1fr)")
    expect(wide.css("table").map { |table| table.classes.include?("suada-whole-words") }).to eq([true, false])
    expect(slide.call("1:2:1", "left", "middle", "right")["style"]).to end_with("minmax(0,1fr) minmax(0,2fr) minmax(0,1fr)")
    expect { slide.call("1:2:1", "left", "right") }.to raise_error(Suada::BuildError, /does not fit 2 columns/)
    expect { slide.call("2:1", "left", settings: %("key":"a")) }.to raise_error(Suada::BuildError, /needs the columns layout/)
    ["2", "0:1", "2:1:1:1", "a:b", 2].each { |value| expect { slide.call(value, "left") }.to raise_error(Suada::BuildError, /invalid value for 'widths'/) }
    write("layouts/columns.html", '<section><h1><slot name="title" accepts="inline" arity="1"></slot></h1><slot name="left" accepts="blocks" arity="0..*"></slot></section>')
    expect(slide.call("3:1", "left")["style"]).to include("3fr")
  end

  it "sets the size of the text on one slide and gives its columns the room that they gain" do
    table = "::: {slot=left}\n| Class | Method | Type |\n|---|---|---|\n| `Parser` | `parse_file` | public |\n:::\n"
    small, normal = [',"font_size":22', ""].map do |size|
      Nokogiri::HTML5.fragment(compile(%(<!-- {"layout":"columns"#{size}} -->\n# T\n\n#{table})).slides.first.html).at_css("section")
    end
    expect([small["style"], normal["style"]]).to eq(["font-size:22px", nil])
    expect([small, normal].map { |section| section.at_css("table").classes.include?("suada-whole-words") }).to eq([true, false])
    ['"26"', 8, 26.5, 201, true].each { |value| expect { compile("<!-- {\"font_size\":#{value}} -->\n# T\n") }.to raise_error(Suada::BuildError, /invalid value for 'font_size'/) }
  end

  it "keeps three columns on every step of a slide that fills the middle slot" do
    sides = %w[left middle right].map { |name| "::: {slot=#{name}}\n#{name}\n:::\n" }
    three, two = [sides, [sides[0], sides[2]]].map do |parts|
      compile(%(<!-- {"layout":"columns"} -->\n# T\n\n#{parts.join("\n+++ {carry}\n\n")})).slides.first.steps.map { |step| Nokogiri::HTML5.fragment(step.html).at_css("section") }
    end
    expect(three.map { |root| [root.classes.include?("suada-thirds"), root.css("div > div").map { |side| side.text.strip }] })
      .to eq([[true, %w[left]], [true, %w[left middle]], [true, %w[left middle right]]])
    expect(two.map { |root| root.classes.include?("suada-thirds") }).to eq([false, false])
    expect { compile("# T\n\n#{sides[1]}") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to include('"layout":"columns"') }
  end

  it "puts content side by side on slides that name the columns layout" do
    right = "::: {slot=right}\n```\n1\n```\n:::\n"
    deck = compile(%(<!-- {"layout":"columns"} -->\n# Two\n\n::: {slot=left}\nText\n:::\n\n#{right}\n---\n\n# Plain\n))
    expect(deck.slides.map(&:layout)).to eq(%w[columns default])
    root = Nokogiri::HTML5.fragment(deck.slides.first.html)
    expect([root.at_css(".slot-left p").text, root.at_css(".slot-right pre").text]).to eq(["Text", "1\n"])
    expect(deck.css).to include(".suada-columns")
    expect(compile("# Plain\n").css).not_to include(".suada-columns")

    {
      %(<!-- {"layout":"columns"} -->\n# Two\n\nText\n) => "put it between ::: {slot=left} and :::",
      "# Two\n\n#{right}" => '{"layout":"columns"}', "# Two\n\n::: columns\nText\n:::\n" => 'name the "columns" layout'
    }.each { |markdown, help| expect { compile(markdown) }.to raise_error(Suada::BuildError) { |error| expect(error.help).to include(help) } }
  end

  it "shows a code title above the code and keeps it in the reading version" do
    deck = compile(%(# One\n\n```ruby {title="a & <b>.rb"}\nputs 1\n```\n))
    step = deck.slides.first.steps.first
    expect(step.html).to match(%r{<div class="suada-code-title">a &amp; &lt;b&gt;.rb</div><pre})
    expect(Suada::Emitter::Static.content(step).last).to include("a &amp; &lt;b&gt;.rb")
  end

  it "suggests numbers without quotes for settings between two --- lines" do
    expect { compile("# A\n\n---\nfont_size: 26\ndim: true\n---\n\n# B\n") }
      .to raise_error(Suada::BuildError) { |error| expect(error.help).to include('"dim":true,"font_size":26}') }
  end

  it "explains slide settings, plugin languages and line numbers written for other tools" do
    {
      "# A\n\n---\nlayout: center\nskip: true\nclass: x\n---\n\n# B\n" => [4, '<!-- {"layout":"center","skip":true} -->'],
      "# A\n\n```mermaid\ngraph TD\n```\n" => [3, "plugins: mermaid"],
      "# A\n\n```mermaid\ngraph TD\nA --> B\nA --- B\n```\n" => [6, "plugins: mermaid"],
      "# A\n\n```qr\nx\n```\n" => [3, "add plugins: qr to the frontmatter"],
      "# A\n\n```ruby {2,3-4}\nputs 1\n```\n" => [3, "{focus=2,3-4}"]
    }.each do |markdown, (line, help)|
      expect { compile(markdown) }.to raise_error(Suada::BuildError) { |error| expect([error.line, error.help]).to match([line, include(help)]) }
    end
    expect(compile("Note: kept\n---\n\nText\n").slides.map(&:title)).to eq(["Note: kept"])
  end

  it "draws Mermaid diagrams with the built-in components" do
    html = lambda do |code, options = ""|
      Nokogiri::HTML5.fragment(compile("# A\n\n```mermaid#{options}\n#{code}\n```\n").slides.first.html)
    end
    flow = html.call("graph TD\nA[R&D] --> B{\"a|b\"}", " {active=2 k=flow}")
    expect([flow.css(".suada-flow .suada-box").map(&:text), flow.at_css("[aria-current]").text, flow.at_css(".suada-flow")["data-direction"], flow.css("[data-k=flow]").size]).to eq([%w[R&D a|b], "a|b", "down", 1])
    calls = html.call("sequenceDiagram\nA->>B: x\nNote over A: One\nNote over B: Two")
    expect([calls.css(".suada-sequence td").map(&:text), calls.css("li").map(&:text)]).to eq([%w[A B x], %w[One Two]])
    expect(html.call("mindmap\n  A\n    B").css(".suada-tree li").size).to eq(2)
  end

  it "highlights code that steps repeat once, and never mixes up languages" do
    code = ->(language, focus) { "# A\n\n```#{language} {focus=#{focus}}\nputs :repeated_across_steps\nif x\n```\n" }
    expect(Rouge::Lexers::Ruby).to receive(:lex).once.and_call_original
    slide = compile([code.call("ruby", 1), code.call("ruby", 2), code.call("text", 1)].join("\n+++\n\n")).slides.first
    steps = slide.steps.map { |step| Nokogiri::HTML5.fragment(step.html).at_css("code") }
    expect(steps.map(&:text).uniq).to eq(["puts :repeated_across_steps\nif x\n"])
    expect(steps.map { |node| node.css(".ss").size }).to eq([1, 1, 0])
    expect(steps.map { |node| node.css(".suada-code-line").index { |line| !line.key?("data-dim") } }).to eq([0, 1, 0])
  end

  it "preserves syntax highlighting inside lists and quotes" do
    deck = compile(<<~MARKDOWN)
      # Nested code

      - List item

        ```ruby
        puts 1
        ```

      > ```ruby
      > puts 2
      > ```
    MARKDOWN
    root = Nokogiri::HTML5.fragment(deck.slides.first.html)

    expect(root.css("li pre code.highlight span.mi")).not_to be_empty
    expect(root.css("blockquote pre code.highlight span.mi")).not_to be_empty
  end

  it "replaces and clears the actual image slot across consecutive carry steps" do
    layout("photo", %w[hero image 0..1], %w[title inline 0..1])
    layout("framed", %w[hero image 0..1], %w[title inline 0..1])
    write("one.png", "one")
    write("two.png", "two")
    deck = compile(<<~MARKDOWN)
      <!-- {"layout":"photo"} -->
      ::: {slot=hero}
      ![First](one.png)
      :::
      +++ {carry layout=framed}
      ![Second](two.png)
      +++ {carry}
      # Caption
      +++ {carry}
      ::: {slot=hero}
      :::
      +++ {carry}
      # Still clear
    MARKDOWN
    steps = Nokogiri::HTML5.fragment(deck.slides.first.html).css("section")
    expect(steps.map { |section| section.css("img").map { |img| img["alt"] } }).to eq([["First"], ["Second"], ["Second"], [], []])
  end

  it "reports the overflowing fragment and the line of missing required content" do
    layout("talk", %w[title inline 1], %w[body blocks 0..*], %w[code code 0..1])
    expect { compile("# Demo\n\n```\none\n```\n\n```\ntwo\n```\n") }.to raise_error(Suada::BuildError) { |e|
      expect([e.kind, e.line, e.slide_key]).to eq([:arity, 7, "demo"])
    }
    expect { compile("Words\n") }.to raise_error(Suada::BuildError) { |e| expect(e.help).to include("heading") }
  end

  it "checks all accepts before arity and names the line of residual content" do
    layout("solo", %w[title inline 1], %w[body list 0..*])
    expect { compile("text\n") }.to raise_error(Suada::BuildError) { |e| expect(e.kind).to eq(:accepts) }
    layout("solo", %w[title inline 1])
    expect { compile("# Hi\n\n- lost\n") }.to raise_error(Suada::BuildError) { |e|
      expect([e.kind, e.line]).to eq([:residual, 3])
    }
  end

  it "assigns lists and tables to a shared slot with a bounded arity" do
    layout("tables", %w[title inline 1], ["body", "list table", "2..3"])
    markdown = "# Mixed\n\n- one\n\n| heading |\n| --- |\n| cell |\n"
    deck = compile(markdown)
    root = Nokogiri::HTML5.fragment(deck.slides.first.html)

    expect(root.css(".slot-body > ul, .slot-body > table").map(&:name)).to eq(%w[ul table])
    expect { compile("# Mixed\n\n- one\n") }.to raise_error(Suada::BuildError) { |error| expect(error.kind).to eq(:arity) }
  end

  it "reports an invalid range at the layout declaration" do
    layout("invalid", %w[title inline 3..2])

    expect { compile("# Title\n") }.to raise_error(Suada::BuildError) do |error|
      expect([error.code, error.line]).to eq(["SU0301", 2])
    end
  end

  it "starts the rest of a wrapped line of code to the right of the longest line" do
    wraps = ["def a", "    if b", "    #{'x' * 24}", "#{' ' * 20}#{'x' * 24}\nend", "a\n#{'x' * 30}"].map do |code|
      Nokogiri::HTML5.fragment(compile("# A\n\n```ruby\n#{code}\n```\n").slides.first.html).at_css("pre")["style"]
    end
    expect(wraps).to eq([nil, nil, "--suada-wrap: 8ch", "--suada-wrap: 12ch", nil])
  end

  it "sets portrait and custom canvas dimensions and exposes a slide variant" do
    deck = compile("---\naspect_ratio: 9:16\n---\n<!-- {\"variant\":\"dark\"} -->\n# Portrait\n")
    expect(Suada::Manifest.for(deck)).to include(canvasWidth: 720, canvasHeight: 1280, aspectRatio: "9:16")
    expect(Nokogiri::HTML5.fragment(deck.slides.first.html).at_css("section")["data-variant"]).to eq("dark")

    custom = compile("---\ncanvas: 900x600\n---\n# Custom\n")
    expect(Suada::Manifest.for(custom)).to include(canvasWidth: 900, canvasHeight: 600, aspectRatio: "3:2")
  end

  it "expands local layout partials and tracks them as build inputs" do
    path = write("layouts/partials/footer.html", "<footer>Local footer</footer>")
    write("layouts/talk.html", <<~HTML)
      <section>
        <slot name="title" accepts="inline" arity="1"></slot>
        <suada-include src="partials/footer.html"></suada-include>
      </section>
    HTML
    deck = compile("# Talk\n")

    expect(deck.slides.first.html).to include("<footer>Local footer</footer>")
    expect(deck.inputs).to include(File.realpath(path))
    File.write(path, '<suada-include src="footer.html"></suada-include>')
    expect { compile("# Talk\n") }.to raise_error(Suada::BuildError, /circular layout partial/)
  end

  it "takes the deck title, author and description from the settings" do
    write("layouts/talk.html", <<~HTML)
      <section><slot name="title" accepts="inline" arity="1"></slot><p data-bind="deck-title"></p><p data-bind="author"></p></section>
    HTML
    deck = compile("---\ntitle: 'A <b> & B'\nauthor: 山田 花子\ndescription: >\n  Two\n  lines\n---\n# Hello\n")
    expect(Nokogiri::HTML5.fragment(deck.slides.first.html).css("p").map(&:text)).to eq(["A <b> & B", "山田 花子"])
    page = Nokogiri::HTML5(Suada::Emitter::Static.index(deck))
    expect(page.title).to eq("A <b> & B")
    expect(page.css("meta[name=author], meta[name=description], meta[property='og:description']").map { |node| node["content"] })
      .to contain_exactly("山田 花子", "Two lines", "Two lines")
    expect(Nokogiri::HTML5(Suada::Emitter::Static.index(compile("# Hello\n"))).at_css("meta[name=author], meta[name=description]")).to be_nil
    expect { compile("---\nauthor:\n---\n# Hello\n") }.to raise_error(Suada::BuildError, /invalid value for 'author'/) { |error| expect(error.line).to eq(2) }
  end

  it "adds a logo to every slide except those that turn the footer off" do
    write("logo.png", "logo")
    slides = %(<!-- {"footer":false} -->\n# Cover\n\n---\n\n# One\n\n---\n\n# Two\n)
    deck = compile("---\nlogo: logo.png\n---\n#{slides}")
    expect(deck.slides.map { |slide| Nokogiri::HTML5.fragment(slide.html).css(".suada-footer > .suada-logo").map { |image| image["src"] } }).to eq([[], deck.assets.keys, deck.assets.keys])
    expect { compile("---\nlogo: lost.png\n---\n#{slides}") }.to raise_error(Suada::BuildError) { |error| expect([error.line, error.message]).to match([2, /lost\.png/]) }
  end

  it "reads an image that repeats on many slides once" do
    write("logo.png", "logo")
    allow(Digest::SHA256).to receive(:file).and_call_original
    compile("---\nlogo: logo.png\n---\n# One\n\n---\n\n# Two\n\n---\n\n# Three\n")
    expect(Digest::SHA256).to have_received(:file).with(a_string_ending_with("logo.png")).once
  end

  it "adds a footer and page number to every slide except those that turn it off" do
    slides = %(<!-- {"footer":false} -->\n# Cover\n\n---\n\n# One\n\n+++\n\n# Two\n)
    footers = lambda do |settings|
      compile("---\n#{settings}\n---\n#{slides}").slides.map { |slide| Nokogiri::HTML5.fragment(slide.html).css(".suada-footer").map { |node| node.css("span").map(&:text) } }
    end
    expect(footers.call("footer: A & <b>\npage_numbers: true")).to eq([[], [["A & <b>", "2"], ["A & <b>", "2"]]])
    expect(footers.call("page_numbers: true")).to eq([[], [["", "2"], ["", "2"]]])
    expect(footers.call("page_numbers: total")).to eq([[], [["", "2 / 2"], ["", "2 / 2"]]])
    expect(footers.call("footer: Draft")).to eq([[], [["Draft"], ["Draft"]]])
    expect(footers.call("page_numbers: false")).to eq([[], []])
    expect(compile("---\nfooter: Draft\n---\n# One\n").css).to include(".suada-footer")
    expect(compile("# One\n").css).not_to include(".suada-footer")
    expect { compile("---\npage_numbers: 3\n---\n# One\n") }.to raise_error(Suada::BuildError, /invalid value for 'page_numbers'/)
  end

  it "shows how much of the deck is done" do
    deck = ->(settings) { compile("---\n#{settings}\n---\n# One\n\n---\n\n# Two\n\n+++\n\n# More\n\n---\n\n<!-- {\"footer\":false} -->\n# End\n") }
    widths = deck.call("progress: true").slides.map { |slide| slide.html.scan(/class="suada-progress" style="width:([\d.]+)%"/).flatten }
    expect(widths).to eq([%w[33.33], %w[66.67 66.67], []])
    expect(deck.call("progress: true").css).to include(".suada-progress")
    expect(deck.call("progress: false").slides.map(&:html).join).not_to include("suada-progress")
  end

  it "reads the country code jp as Japanese and names the lowercase spelling of a theme" do
    langs = %w[jp JP jp-JP ja en jpr].map { |lang| compile("---\nlang: #{lang}\n---\n# A\n").settings[:lang] }
    expect(langs).to eq(%w[ja ja ja-JP ja en jpr])
    ["theme: Dark", "transition: Fade"].each do |setting|
      expect { compile("---\n#{setting}\n---\n# A\n") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to include("lowercase") }
    end
  end

  it "reports every wrong setting in one run" do
    expect { compile("---\nmarp: true\ntitle: T\nstyle: x\npage_numbers: 3\n---\n# One\n") }.to raise_error(Suada::BuildErrors) do |error|
      expect(error.errors.map { |item| [item.line, item.message[/'\w+'/]] }).to eq([[2, "'marp'"], [4, "'style'"], [5, "'page_numbers'"]])
      expect(error.errors[1].help).to include("css/local.css")
    end
  end

  it "suggests steps for line numbers written for another tool" do
    { "{1|2-3|all}" => "{focus=1|2-3|all}", "[1|2-3|*]" => "{focus=1|2-3|all}", "{2,3}" => "{focus=2,3}" }.each do |lines, attribute|
      expect { compile("# One\n\n```js #{lines}\na\nb\nc\n```\n") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to eq("write #{attribute}") }
    end
    expect { compile("# One\n\n```js {title=\"[1|2]\" focus=1}\na\n```\n") }.not_to raise_error
  end

  it "binds deck, slide, and section values as escaped text" do
    write("layouts/talk.html", <<~HTML)
      <section>
        <slot name="title" accepts="inline" arity="1"></slot>
        <footer>
          <span data-bind="deck-title"></span>
          <span data-bind="title"></span>
          <span data-bind="section"></span>
          <span data-bind="date"></span>
          <span data-bind="page"></span>/<span data-bind="total"></span>
        </footer>
      </section>
    HTML
    deck = compile(<<~MARKDOWN)
      ---
      date: 2026-12-05
      ---
      <!-- {"section":"Intro","time":"1m"} -->
      # First & last

      ---

      <!-- {"section":"<Details>","time":"1m"} -->
      # Second
    MARKDOWN
    root = Nokogiri::HTML5.fragment(deck.slides.fetch(1).html)

    expect(root.css("footer span").map(&:text)).to eq(["First & last", "Second", "<Details>", "2026-12-05", "2", "2"])
    expect(root.at_css("footer details")).to be_nil
  end

  it "lists the sections of the deck in an agenda and marks the one on screen" do
    agenda = "::: {use=agenda}\n:::"
    text = "<!-- {\"section\":\"Start\"} -->\n# はじめに\n\n#{agenda}\n\n---\n\n# Detail\n\n---\n\n<!-- {\"key\":\"plan\",\"section\":\"<Plan>\"} -->\n# Next\n\n#{agenda}\n"
    write("deck.md", text)
    session = Suada::Pipeline::Session.new(File.join(@dir, "deck.md"))
    lists = -> { session.compile.slides.values_at(0, 2).map { |slide| Nokogiri::HTML5.fragment(slide.html).css(".suada-agenda li") } }
    first, last = lists.call
    expect(first.map { |item| [item.text, item.at_css("a")["href"], item["aria-current"]] }).to eq([["Start", "#slide-1", "true"], ["<Plan>", "#plan", nil]])
    expect(last.map { |item| item["aria-current"] }).to eq([nil, "true"])
    links = []
    Suada::CompilationContext.broken_links(session.compile) { |error| links << error }
    expect(links).to be_empty

    write("deck.md", text.sub("<Plan>", "Design"))
    expect(lists.call.map { |list| list.map(&:text) }).to eq([%w[Start Design]] * 2)
    write("deck.md", "# Alone\n\n#{agenda}\n")
    expect { session.compile }.to raise_error(Suada::BuildErrors, /no sections to list/)
    write("deck.md", "<!-- {\"section\":\"A\"} -->\n# A\n\n::: {use=agenda}\n- Mine\n:::\n")
    expect { session.compile }.to raise_error(Suada::BuildErrors, /invalid content for 'agenda'/)
  end

  it "picks only one compatible layout and explains rejected alternatives" do
    layout("short", %w[title inline 1])
    layout("long", %w[title inline 1], %w[body blocks 1..*])
    deck = compile("# Title\n\nhello\n")
    expect(deck.slides.first.layout).to eq("long")
    expect(deck.traces.fetch("title/1")).to include("short", "long", "matched", "type-driven dispatch")
    layout("copy", %w[title inline 1], %w[body blocks 1..*])
    expect { compile("# Title\n\nhello\n") }.to raise_error(Suada::BuildError, /copy.*long/m)
    expect { compile("hello\n") }.to raise_error(Suada::BuildError, /copy.*long.*short/m)
    expect(compile("<!-- {\"layout\":\"copy\"} -->\n\n# Title\n\nhello\n").slides.first.layout).to eq("copy")
  end

  it "dispatches each step and keeps a single slide API" do
    layout("first", %w[title inline 1])
    layout("second", %w[title inline 1], %w[body blocks 1])
    slide = compile("# Start\n\n+++ {layout=second}\n\n# End\n\nBody").slides.first
    expect(slide.title).to eq("Start")
    expect(slide.steps.map(&:layout)).to eq(%w[first second])
    expect(slide.html).to eq(slide.steps.map(&:html).join)
    sections = Nokogiri::HTML5.fragment(slide.html).css("section")
    expect(sections.map { |node| [node["data-step"], node["data-steps"]] }).to eq([%w[1 2], %w[2 2]])
  end

  it "reports the step where a required slot is missing" do
    expect { compile("# Start\n\n+++\nNo heading") }.to raise_error(Suada::BuildError) { |error|
      expect([error.kind, error.slide_number, error.step_number]).to eq([:arity, 1, 2])
    }
  end

  it "checks CSS step numbers in the selected slide" do
    write("css/base.css", "[data-slide-key=start][data-step='3'] {}")
    expect { compile("# Start\n+++\n# End") }.to raise_error(Suada::BuildError, /step/)
  end

  it "places explicit slots and refuses unknown slots even when the group is empty" do
    layout("columns", %w[title inline 1], %w[left blocks 0..*], %w[right blocks 0..*])
    slide = compile("# Both\n\n::: {slot=left}\nalpha\n:::\n\n::: {slot=right}\nbeta\n:::\n").slides.first
    root = Nokogiri::HTML5.fragment(slide.html)
    expect(root.at_css(".slot-left").text.strip).to eq("alpha")
    expect(root.at_css(".slot-right").text.strip).to eq("beta")
    expect { compile("# Both\n\n::: {slot=missing}\n:::\n") }.to raise_error(Suada::BuildError, /missing/)
  end

  it "validates selectors inside media rules and preserves line numbers and quoted strings" do
    write("css/base.css", "/* .slot-nope */\n@media screen {\n[data-slide-key='intro'] .slot-title {content: '\"{};.slot-nope\"'}\n}")
    expect(compile("# Intro").css).to include(".slot-title")
    write("css/base.css", "/* \n */\n@media screen {\n[data-slide-key='typo'] .slot-title {}\n}")
    expect { compile("# Intro") }.to raise_error(Suada::BuildError) { |e|
      expect([e.kind, e.line, e.help]).to eq([:theme, 4, "known keys: intro"])
    }
  end

  it "rejects a keyed slot reference from a different layout" do
    layout("short", %w[title inline 1])
    layout("long", %w[title inline 1], %w[body blocks 1..*])
    write("css/theme.css", "[data-slide-key='hi'] .slot-body { color: red }")
    expect { compile("# Hi") }.to raise_error(Suada::BuildError, /body/)
  end

  it "packages and deduplicates local images and rejects external paths" do
    layout("photo", %w[title inline 1], %w[photo image 1..*])
    write("images/test.png", "example")
    result = compile("# Photo\n\n![alt](images/test.png)\n\n![alt again](images/test.png)\n")
    expect(result.assets.keys).to eq(["assets/50d858e0985ecc7f-test.png"])
    expect(Nokogiri::HTML5.fragment(result.slides.first.html).css("img").map { |img| img["alt"] })
      .to eq(["alt", "alt again"])
    expect(result.inputs).to include(File.join(@dir, "images/test.png"))
    %w[https://example.org/p.png ../outside.png /absolute.png missing.png bad.txt].each do |path|
      expect { compile("# Photo\n\n![alt](#{path})\n") }.to raise_error(Suada::BuildError) { |e| expect(e.kind).to eq(:asset) }
    end
  end

  it "darkens a background image only where a slide asks for it" do
    write("photo.png", "photo")
    deck = compile(%(<!-- {"background":"photo.png","dim":true} -->\n# Dim\n\n---\n\n<!-- {"background":"photo.png"} -->\n# Plain\n))
    expect(deck.slides.map { |slide| slide.html.include?("data-dim-background") }).to eq([true, false])
    expect(deck.css).to include(".suada-slide[data-dim-background]")
    expect(compile("# Plain\n").css).not_to include("data-dim-background")
    expect { compile("<!-- {\"dim\":true} -->\n# Dim\n") }.to raise_error(Suada::BuildError, /dim needs a background image/)
  end

  it "keeps emoji in the descriptions of images" do
    write("a.png", "image")
    html = compile("# A\n\nPress ![party :tada:](a.png) now.\n\n![:+1: chart](a.png)\n").slides.first.html
    expect(Nokogiri::HTML5.fragment(html).css("img").map { |image| image["alt"] }).to eq(["party 🎉", "👍 chart"])
  end

  it "ranks matching layouts by priority and then by empty slots, and explains a tie" do
    layout("roomy", %w[title inline 1], %w[body blocks 0..*])
    layout("tight", %w[title inline 1])
    chosen = -> { compile("---\ndispatch: ranked\n---\n# A\n").slides.first.layout }
    expect { compile("# A\n") }.to raise_error(Suada::BuildError, /multiple layouts match/) { |error| expect([error.code, error.help]).to match(["SU0402", /\Achoose a layout/]) }
    expect { compile("---\ndispatch: ranked\n---\ntext\n") }.to raise_error(Suada::BuildError, /no layout matches/) { |error| expect([error.code, error.help]).to match(["SU0403", /\Achoose a layout/]) }
    expect(chosen.call).to eq("tight")
    write("layouts/roomy.html", '<section data-priority="1"><slot name="title" accepts="inline" arity="1"></slot><slot name="body" accepts="blocks" arity="0..*"></slot></section>')
    expect(chosen.call).to eq("roomy")
    layout("copy", %w[title inline 1])
    File.unlink(File.join(@dir, "layouts/roomy.html"))
    expect { chosen.call }.to raise_error(Suada::BuildError, /multiple layouts match: copy, tight/) { |error| expect(error.help).to start_with("give one matching layout a higher data-priority") }
  end

  it "asks for a slot group when several slots can take an image" do
    layout("pair", %w[title inline 1], %w[left image 0..1], %w[right image 0..1])
    write("a.png", "image")
    expect { compile("# A\n\n![A](a.png)\n") }.to raise_error(Suada::BuildError, /multiple image slots/) { |error|
      expect([error.line, error.help]).to eq([3, "use an explicit slot group to choose one of: left, right"])
    }
    expect(compile("# A\n\n::: {slot=right}\n![A](a.png)\n:::\n").slides.first.html).to include('class="slot-right"')
  end

  it "fills a slide with a color and picks a text color that can be read on it" do
    slide = ->(settings) { compile("<!-- {#{settings}} -->\n# A\n").then { |deck| [Nokogiri::HTML5.fragment(deck.slides.first.html).at_css("section"), deck.css] } }
    shade = ->(color) { slide.call(%("background":"#{color}")).first["data-backdrop"] }
    expect(%w[#000 #1e2761 #767676 #7f7f7f #808080 #fdeccf #FFF].map(&shade)).to eq(%w[dark dark dark dark light light light])
    expect(%w[#f00 #0f0 #00f].map(&shade)).to eq(%w[dark light dark])
    section, css = slide.call('"background":"#1e2761"')
    expect(section["style"]).to include("background:#1e2761")
    expect([css.include?('[data-backdrop="dark"]'), css.include?('[data-backdrop="light"]')]).to eq([true, false])
    ["#1e276", "#12345678", "#photo.png"].each { |value| expect { shade.call(value) }.to raise_error(Suada::BuildError) { |error| expect(error.help).to include("#1e2761") } }
    expect { slide.call('"background":"#000","dim":true') }.to raise_error(Suada::BuildError, /dim darkens an image/)
    write("part/one.md", %(<!-- {"background":"#1e2761"} -->\n# Part\n))
    write("suada.yml", "chapters: [part/one.md]\n")
    expect(compile("# First\n").slides.last.html).to include("background:#1e2761")
  end

  it "packages sized images, backgrounds and local media with native playback controls" do
    write("diagram.png", "diagram")
    write("sample.mp4", "video")
    write("sample.mp3", "audio")
    deck = compile(<<~MARKDOWN)
      <!-- {"background":"diagram.png"} -->
      # Demo

      ![A & B](diagram.png){width=40% fit=contain}

      ![Demo](sample.mp4){play}

      ![Listen](sample.mp3)
    MARKDOWN
    section = Nokogiri::HTML5.fragment(deck.slides.first.html).at_css("section")
    image = section.at_css("img")
    expect(image["alt"]).to eq("A & B")
    expect(image["style"]).to include("width:40%", "object-fit:contain")
    expect(section["style"]).to include(image["src"])
    expect(section.at_css('video[controls][data-play]')["aria-label"]).to eq("Demo")
    expect(section.at_css('audio[controls]:not([data-play])')["aria-label"]).to eq("Listen")
    expect(deck.assets.values.map { |path| File.basename(path) }).to contain_exactly("diagram.png", "sample.mp4", "sample.mp3")
  end

  it "links images, puts several from one paragraph in the image slot and keeps others in the text" do
    write("a.png", "a")
    write("b.png", "b")
    section = lambda do |markdown|
      Nokogiri::HTML5.fragment(compile("# Demo\n\n#{markdown}\n").slides.first.html).at_css("section")
    end
    link = section.call("[![A](a.png)](https://example.com/?a=1&b=2){width=40%}").at_css(".slot-image > a")
    expect([link["href"], link["style"], link.at_css("img")["style"]]).to eq(["https://example.com/?a=1&b=2", "width:40%", "width:100%"])
    expect(section.call("[![A](a.png)](javascript:alert)").at_css(".slot-image > a")["href"]).to eq("")
    pair = section.call("![A](a.png){width=30%} ![B](b.png)\n[![C](a.png)](#demo)").css(".slot-image img")
    expect(pair.map { |image| image["alt"] }).to eq(%w[A B C])

    text = section.call(<<~MARKDOWN)
      Press ![Save & go](a.png){height=32px} now.[^n]

      | ![B](b.png) |
      | --- |
      | [![C](a.png) more](#demo) |

      [^n]: See ![N](b.png).
    MARKDOWN
    images = text.css("img")
    expect(images.map { |image| image["src"] }).to all(start_with("assets/"))
    expect(images.map { |image| image["alt"] }).to contain_exactly("Save & go", "B", "C", "N")
    expect(text.at_css("p").to_html).to include('style="height:32px"', "> now.")
    expect(text.at_css("[data-suada-line]")).to be_nil
  end

  it "shows the title of a standalone image as a caption that moves with the image" do
    write("a.png", "a")
    deck = compile(<<~'MARKDOWN')
      # Demo

      ![A](a.png "Source: <b> & \"x\", https://example.com/a_b*c*"){width=40% height=50%}

      +++ {carry}

      Text

      ---

      # Pixels

      [![A](a.png "Source")](https://example.com){height=80px}

      ---

      # Text

      Press ![A](a.png "Hidden") now.
    MARKDOWN
    first, second = deck.slides.first.steps.map { |step| Nokogiri::HTML5.fragment(step.html).at_css(".slot-image > figure") }
    expect(first.at_css("figcaption").inner_html).to eq('Source: &lt;b&gt; &amp; "x", https://example.com/a_b*c*')
    expect([first["style"], first.at_css("img")["style"], first.at_css("img")["alt"]]).to eq(["width:40%;height:50%", "width:100%", "A"])
    expect(second.css("[data-k]").map { |node| node["data-k"] }).to eq(first.css("[data-k]").map { |node| node["data-k"] }).and have_attributes(size: 2)
    pixels = Nokogiri::HTML5.fragment(deck.slides[1].html).at_css(".suada-figure")
    expect([pixels["style"], pixels.at_css("a > img")["style"]]).to eq([nil, "height:80px"])
    expect(deck.slides[2].html).not_to match(/figcaption|Hidden/)
  end

  it "resolves an image in the text from its chapter and reports a missing one on its line" do
    write("suada.yml", "chapters: [part/one.md]\n")
    write("part/icon.png", "icon")
    write("part/one.md", "# Part\n\nText ![Icon](icon.png)\n")
    deck = compile("# Root\n")
    expect(deck.assets.values).to eq([File.join(@dir, "part/icon.png")])
    ["Text\n![Icon](https://example.com/icon.png)", "\n![Icon](https://example.com/icon.png)"].each do |image|
      write("part/one.md", "# Part\n\n#{image}\n")
      expect { compile("# Root\n") }.to raise_error(Suada::BuildError, /local relative image path/) do |error|
        expect([File.basename(error.file), error.line]).to eq(["one.md", 4])
      end
    end
  end

  it "reads files whose names start with a tilde from the deck" do
    write("suada.yml", "chapters: [~part.md]\n")
    write("~part.md", "# Part\n\n![Icon](~icon.png)\n\n---\n\n# Code\n\n```ruby {src=~a.rb range=1}\n```\n")
    write("~icon.png", "icon")
    write("~a.rb", "tilde = 1\n")
    write("~a.css", "h1 { color: teal }\n")
    write("layouts/default.html", File.read(File.join(Suada::AssetResolver::DEFAULTS, "layouts/default.html")).sub("</section>", %(<suada-include src="partials/a.html"></suada-include></section>)))
    write("layouts/partials/a.html", %(<suada-include src="~foot.html"></suada-include>))
    write("layouts/partials/~foot.html", "<p>Foot</p>")
    deck = compile("---\ncss: ~a.css\n---\n# Root\n")
    expect(deck.slides.map(&:html).join).to include("Foot", "tilde")
    expect(deck.assets.values).to eq([File.join(@dir, "~icon.png")])
  end

  it "maps only referenced footnotes to each step, including across explicit slot fences" do
    deck = compile(<<~MARKDOWN)
      # First
      ::: {slot=body}
      First[^one] again[^one], then second[^two].
      :::

      +++ {carry}

      Second only[^two].

      [^two]: *Second* note.
      [^one]: First note.
    MARKDOWN
    steps = Nokogiri::HTML5.fragment(deck.slides.first.html).css("section.suada-slide")
    expect(steps.map { |step| step.css(".slot-footnotes li").map { |li| li.text.strip } })
      .to match([[a_string_including("First note."), a_string_including("Second note.")], [a_string_including("Second note.")]])
    expect(steps.last.at_css(".slot-footnotes em").text).to eq("Second")
    expect(steps.first.css(".slot-footnotes li > p").map(&:text)).to eq(["First note. ↩ ↩", "Second note. ↩"])
    ids = steps.flat_map { |step| step.css("[id]").map { |node| node["id"] } }
    expect(ids.uniq).to eq(ids)
    steps.each do |step|
      step.css("a[href^='#']").each { |link| expect(step.css("[id]").map { |node| node["id"] }).to include(link["href"][1..]) }
    end
  end

  it "rejects out-of-deck media and backgrounds at the author line" do
    ["![Demo](https://example.org/demo.mp4)", '<!-- {"background":"https://example.org/slide.png"} -->'].each do |line|
      expect { compile("# A\n\n#{line}") }.to raise_error(Suada::BuildError) { |error| expect([error.kind, error.line]).to eq([:asset, 3]) }
    end
  end

  it "accepts SVGs with explicit dimensions or a view box and rejects the others" do
    layout("photo", %w[photo image 1])
    ['width="100%" height="20"', 'height="20"', "", 'viewBox="0 0 0 20"', 'viewBox="0 0 40"', 'viewBox="0 0 a b"', 'width="0" height="20" viewBox="0 0 40 20"', 'width="calc(1px)" viewBox="0 0 40 20"'].each do |size|
      write("drawing.svg", %(<svg xmlns="http://www.w3.org/2000/svg" #{size} />))
      expect { compile("![alt](drawing.svg)") }.to raise_error(Suada::BuildError, /width/), size
    end
    ['width="20" height="10"', 'viewBox="0 0 40 20"', 'viewBox=" -1.5,0 4e1 20 " width="100%"', 'width="1em" height="1em" viewBox="0 0 40 20"'].each do |size|
      write("drawing.svg", %(<svg xmlns="http://www.w3.org/2000/svg" #{size} />))
      expect(compile("![alt](drawing.svg)").assets.size).to eq(1), size
    end
  end

  it "reports layout contracts at their original line and resolves explicit paths strictly" do
    layout("broken", %w[title inline 1], %w[body garbage 1])
    expect { compile("# Hi") }.to raise_error(Suada::BuildError) { |e| expect([e.kind, e.line]).to eq([:layout, 3]) }
    expect { compile("---\nlayouts: missing\n---\n# Hi") }.to raise_error(Suada::BuildError) { |e|
      expect([e.kind, e.line]).to eq([:asset, 2])
    }
  end

  it "rejects the deck itself as a stylesheet or layout at the setting's line" do
    %w[css layouts].each do |setting|
      markdown = "---\nlang: en\n#{setting}: deck.md\n---\n# Talk\n\n<!-- private note -->"
      expect { compile(markdown) }.to raise_error(Suada::BuildError) { |error|
        expect([error.kind, error.file, error.line]).to eq([:asset, File.join(@dir, "deck.md"), 3])
      }
    end
  end

  it "rejects an asset link that points at the source Markdown" do
    File.symlink("deck.md", File.join(@dir, "theme.css"))
    expect { compile("---\ncss: theme.css\n---\n# Title") }.to raise_error(Suada::BuildError) { |error|
      expect([error.kind, error.line]).to eq([:asset, 2])
    }
  end

  it "rejects the source deck masquerading as an image" do
    layout("photo", %w[photo image 1])
    File.symlink("deck.md", File.join(@dir, "photo.png"))
    expect { compile("![alt](photo.png)\n\n<!-- private note -->") }.to raise_error(Suada::BuildError) { |error|
      expect([error.kind, error.line]).to eq([:asset, 1])
    }
  end

  it "leaves the previous build intact when an image changes after compilation" do
    layout("photo", %w[photo image 1])
    source = "![alt](picture.png)"
    write("picture.png", "first image")
    rendered = compile(source)
    out = File.join(@dir, "dist")
    Suada::Emitter::Distribution.write(rendered, out:)
    expected = File.join(out, rendered.assets.keys.fetch(0))

    write("picture.png", "updated image")
    expect { Suada::Emitter::Distribution.write(rendered, out:) }.to raise_error(Suada::BuildError) { |error|
      expect(error.kind).to eq(:asset)
    }
    expect(File.binread(expected)).to eq("first image")
  end

  it "reports the earliest slide's contract violation before a later layout error" do
    markdown = "No title\n\n---\n\n<!-- {\"layout\":\"absent\"} -->\n# Two\n"
    expect { compile(markdown) }.to raise_error(Suada::BuildError) { |error|
      expect([error.kind, error.slide_number]).to eq([:arity, 1])
    }
  end

  it "preserves all blocks for repeated code and image slots" do
    layout("code", %w[code code 1..*])
    doc = compile("```\n<one>\n```\n\n```\ntwo\n```")
    blocks = Nokogiri::HTML5.fragment(doc.slides.first.html).css(".slot-code code").map { |node| node.text.strip }
    expect(blocks).to eq(["<one>", "two"])
  end

  it "rejects images that resolve through symlinks outside the deck" do
    Dir.mktmpdir do |outside|
      secret = File.join(outside, "photo.png")
      File.write(secret, "private")
      File.symlink(secret, File.join(@dir, "photo.png"))
      layout("photo", %w[image image 1])
      expect { compile("![alt](photo.png)") }.to raise_error(Suada::BuildError, /inside the deck/)
    end
  end

  it "exposes checked and rendered slides through their phase factories" do
    deck = compile("# Heading")
    expect { deck.with(slides: []) }.to raise_error(NoMethodError)
  end

  it "requires a checked deck to construct the rendered phase" do
    expect { Suada::Deck::Checked.new }.to raise_error(NoMethodError)
    parsed = Suada::Deck::Parsed.parse(Suada::Source.read(write("deck.md", "# Title")))
    expect { Suada::Deck::Rendered.render(parsed) }.to raise_error(NoMatchingPatternError)
  end
end
