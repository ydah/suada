# frozen_string_literal: true

require "open3"
require "tmpdir"
require "timeout"
require "uri"
require "suada/lsp"

RSpec.describe Suada::LSP, ".uri" do
  it "encodes Windows drive paths as local file URIs" do
    uri = described_class.uri("C:/Talk folder/deck #1.md")
    expect(uri).to eq("file:///C:/Talk%20folder/deck%20%231.md")
    expect(URI.parse(uri).host).to eq("")
  end
end

RSpec.describe "suada lsp" do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = File.realpath(dir)
      @path = File.join(@dir, "my deck.md")
      @uri = Suada::LSP.uri(@path)
      File.write(@path, "# On disk\n")
      Open3.popen3(RbConfig.ruby, File.expand_path("../../exe/suada", __dir__), "lsp") do |input, output, error, thread|
        @input, @output, @error = input.binmode, output.binmode, error
        Timeout.timeout(10) { example.run }
      ensure
        input.close
        thread.join(5) || Process.kill("KILL", thread.pid)
      end
    end
  end

  def send_message(method, params = {}, id: nil)
    json = JSON.generate({ jsonrpc: "2.0", method:, params:, id: }.compact)
    @input.write("Content-Length: #{json.bytesize}\r\n\r\n#{json}")
    @input.flush
  end

  def receive
    header = @output.gets || raise("server exited: #{@error.read}")
    expect(@output.gets).to eq("\r\n")
    JSON.parse(@output.read(Integer(header.split.last)))
  end

  def request(method, params = {})
    send_message(method, params, id: 1)
    loop do
      response = receive
      return response.fetch("result") { raise response.inspect } if response.key?("id")
    end
  end

  def open_document(uri, text)
    send_message("textDocument/didOpen", { textDocument: { uri:, version: 1, text: } })
  end

  def pos(line, character) = { line:, character: }
  def point(line, character, uri = @uri) = { textDocument: { uri: }, position: pos(line, character) }

  it "previews the stack operation at the cursor and the first traversal event" do
    request("initialize")
    open_document(@uri, "# Values\n::: {use=stack}\n~~~\npush 1\npush 2\npop\n~~~\n:::\n\n---\n\n# Tree\n::: {use=traversal}\n- a\n  - b\n:::\n")
    expect(request("suada/preview", point(3, 0))["html"]).to include("push 1")
    expect(request("suada/preview", point(4, 0))["html"]).to include("push 2")
    expect(request("suada/preview", point(13, 0))["html"]).to include(">enter<")
  end

  it "previews the queue operation at the cursor" do
    request("initialize")
    open_document(@uri, "# Jobs\n::: {use=queue}\n~~~\nenqueue A\nenqueue B\ndequeue\n~~~\n:::\n")
    expect(request("suada/preview", point(4, 0))["html"]).to include("enqueue B")
    expect(request("suada/preview", point(5, 0))["html"]).to include(">dequeue<")
  end

  it "gives the preview adjacent steps for motion inspection" do
    request("initialize")
    open_document(@uri, "# First\n\n+++\n\n# Second\n")
    expect(request("suada/preview", point(4, 1))).to include("html" => include("Second"), "previous" => include("First"))
  end

  it "recovers from invalid JSON and rejects split UTF-16 edits without losing the buffer" do
    @input.write("Content-Length: 1\r\n\r\n{")
    @input.flush
    expect(receive.dig("error", "code")).to eq(-32700)
    request("initialize")
    open_document(@uri, "# 😀 title\n")
    expect(receive.dig("params", "diagnostics")).to be_empty
    send_message("textDocument/didChange", { textDocument: { uri: @uri, version: 2 }, contentChanges: [
      { range: { start: pos(0, 3), end: pos(0, 4) }, text: "bad" }
    ] })
    expect(request("suada/preview", point(0, 0)).fetch("html")).to include("😀 title")
    send_message("textDocument/didChange", { textDocument: { uri: @uri, version: 2 }, contentChanges: [
      { range: { start: pos(0, 2), end: pos(0, 4) }, text: "New" }
    ] })
    expect(receive.dig("params", "diagnostics")).to be_empty
    expect(request("suada/preview", point(0, 0)).fetch("html")).to include("New title")
  end

  it "uses unsaved text for diagnostics, quick fixes, completion, navigation, rename, outlines and preview" do
    css = File.join(@dir, "css", "local.css")
    Dir.mkdir(File.dirname(css))
    File.write(css, %([data-slide-key="intro"] [data-k="one"] { color: red; content: '[data-k="one"]'; }\n))
    css_uri = Suada::LSP.uri(css)
    text = <<~DECK
      <!-- {"key":"intro","layout":"defaultt","section":"Opening","time":"1m"} -->
      # 😀 [first]{k=one}
      ::: {call=one}
      A caption
      :::
      ```text
      [example]{k=one}
      ```
      Literal `[example]{k=one}`.
    DECK
    expect(request("initialize").fetch("capabilities")).to include("renameProvider", "definitionProvider")
    open_document(@uri, text)
    diagnostic = receive.dig("params", "diagnostics", 0)
    expect(diagnostic.fetch("code")).to eq("SU0401")
    actions = request("textDocument/codeAction", { textDocument: { uri: @uri }, range: diagnostic.fetch("range"), context: { diagnostics: [diagnostic] } })
    edit = actions.first.fetch("edit").fetch("changes").fetch(@uri).first
    expect(edit.fetch("newText")).to eq("default")
    send_message("textDocument/didChange", { textDocument: { uri: @uri, version: 2 }, contentChanges: [{ range: edit["range"], text: "default" }] })
    expect(receive.dig("params", "diagnostics").map { |item| item["severity"] }).not_to include(1)
    expect(request("textDocument/documentSymbol", { textDocument: { uri: @uri } }).first).to include("name" => "Opening", "children" => [include("name" => "intro")])
    expect(request("textDocument/hover", point(1, 7)).dig("contents", "value")).to include("default (explicit)")
    expect(request("textDocument/completion", point(2, 10)).map { |item| item["label"] }).to include("one")
    expect(request("textDocument/definition", point(2, 11)).first).to include("uri" => @uri, "range" => { "start" => { "line" => 1, "character" => 15 }, "end" => { "line" => 1, "character" => 18 } })
    open_document(css_uri, File.read(css))
    expect(request("textDocument/definition", point(0, 17, css_uri)).first.dig("range", "start", "line")).to eq(0)
    rename = request("textDocument/rename", point(1, 16).merge(newName: "two")).fetch("changes")
    expect(rename.fetch(@uri).size).to eq(2)
    expect(rename.fetch(css_uri).size).to eq(1)
    expect(request("suada/preview", point(3, 0))).to include("html" => include("A caption"), "line" => 0)
    send_message("textDocument/didChange", { textDocument: { uri: css_uri, version: 2 }, contentChanges: [{ text: "[data-slide-key=missing] { color: blue }" }] })
    published = [receive, receive].find { |message| message.dig("params", "uri") == css_uri }
    expect(published.dig("params", "diagnostics", 0, "code")).to eq("SU0601")
    expect(File.read(@path)).to eq("# On disk\n")
    expect(request("shutdown")).to be_nil
    send_message("exit")
  end
  it "offers the suggested name as a quick fix on the misspelled word" do
    request("initialize")
    [
      ["---\ntransitoin: fade\n---\n# A\n", 1, "transitoin", "transition"],
      ["---\npaginate: true\n---\n# A\n", 1, "paginate", "page_numbers"], ["# 😀\n\n+++ {carryy}\n\nx\n", 2, "carryy", "carry"],
      ["# A\n\n```rubyy\nx\n```\n", 2, "rubyy", "ruby"], ["# Alpha\n\nSee 😀 [b](#btea).\n\n---\n\n# Beta\n", 2, "btea", "beta"],
      ["# Alpha\n\nSee [b](#Beta).\n\n---\n\n# Beta\n", 2, "Beta", "beta"], [%(<!-- {"background":"nvay"} -->\n# A\n), 0, "nvay", "navy"],
      [%(<!-- {"hidden":true} -->\n# A\n), 0, "hidden", "skip"], ["---\ntransition: none\n---\n# A\n", 1, "none", "cut"],
      ["---\ndate: 2026/1/5\n---\n# A\n", 1, "2026/1/5", "2026-01-05"]
    ].each.with_index(1) do |(text, line, typo, name), version|
      if version == 1 then open_document(@uri, text)
      else send_message("textDocument/didChange", { textDocument: { uri: @uri, version: }, contentChanges: [{ text: }] })
      end
      diagnostic = receive.dig("params", "diagnostics", 0)
      start = text.lines[line].split(typo).first.encode("UTF-16LE").bytesize / 2
      expect(diagnostic).to include("severity" => name == "beta" ? 2 : 1, "range" => { "start" => { "line" => line, "character" => start }, "end" => { "line" => line, "character" => start + typo.size } })
      actions = request("textDocument/codeAction", { textDocument: { uri: @uri }, range: diagnostic["range"], context: { diagnostics: [diagnostic] } })
      expect(actions).to contain_exactly(include("title" => "Change to '#{name}'", "edit" => { "changes" => { @uri => [{ "range" => diagnostic["range"], "newText" => name }] } }))
    end
  end

  it "offers a quick fix that corrects the reported line" do
    File.write(File.join(@dir, "my chart.svg"), '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 4 3"></svg>')
    { "# A\n\ntext\n---\n\n# B\n" => "\n---", "#\u3000A\n" => "# A", "# A\n\n##B\n" => "## B", "# A\n\n😀 ** 太字 ** と\n" => "😀 **太字** と",
      "# A\n\n[a] (https://example.org) b\n" => "[a](https://example.org) b", "# A\n\n![Chart](my chart.svg)\n" => "![Chart](my%20chart.svg)",
      "# A\n\n::: bars\n| a | b |\n|---|---|\n| x | 1 |\n:::\n" => "::: {use=bars}", "# A\n\n~~~diff ruby:a.rb\n+x\n~~~\n" => '~~~ruby {diff title="a.rb"}',
      "---\ntitle: Meetup #3\n---\n# A\n" => 'title: "Meetup #3"', "<!-- {key: intro} -->\n# A\n" => '<!-- {"key":"intro"} -->', "# A\n\n<!-- open\n" => nil,
      "# A\n\n・a\n\u3000・b\n\nc\n" => "- a\n  - b", "# A\n\n１．a\n2.b\n" => "1. a\n2. b", "# A\n\n＃＃ B\n" => "## B",
      "# A\n\n\\[\nx^2\n\\]\n" => "$$\nx^2\n$$", "# A\n\nso \\( x^2 \\) is\n" => "so $x^2$ is", "# A\n\n![[my chart.svg|300]]\n" => "![](my%20chart.svg)" }.each do |text, line|
      deck = Suada::LSP::Deck.new(@uri, text, 0)
      deck.compile({}, { @path => text })
      found = deck.errors.first.diagnostic
      fixed = deck.correction(found)
      next expect(fixed).to(be_nil) unless line

      expect(fixed.fixes.first.dig(:edits, 0, :text)).to eq(line)
      lines = text.lines(chomp: true)
      File.write(@path, [*lines.first(found.span.line - 1), line, *lines.drop(found.span.line - 1 + [1, line.count("\n") + (line.start_with?("\n") ? 0 : 1)].max), ""].join("\n"))
      expect(Suada::Lint.static(Suada.compile(@path))).to eq([])
    end
  end

  it "follows excerpt definitions and source references with unsaved UTF-16 files" do
    source = File.join(@dir, "🙂.rb")
    File.write(source, "unused\n  puts 'disk'\n")
    source_uri = Suada::LSP.uri(source)
    open_document(@uri, "# Title\n\n```ruby {src=🙂.rb range=2 dedent}\n```\n")
    expect(receive.dig("params", "diagnostics")).to be_empty
    definition = request("textDocument/definition", point(2, 16))
    expect(definition.first).to include("uri" => source_uri)
    expect(definition.first.dig("range", "start")).to eq("line" => 1, "character" => 2)
    open_document(source_uri, "unused\n  puts '😀'\n")
    expect(request("suada/preview", point(2, 0)).fetch("html")).to include("😀")
    references = request("textDocument/references", point(1, 4, source_uri))
    expect(references.first.fetch("uri")).to eq(@uri)
    expect(references.first.dig("range", "start", "line")).to eq(2)
  end

  it "offers present call targets and reachable past from targets only" do
    open_document(@uri, <<~DECK)
      # Title
      [a]{k=first}

      +++ {carry}

      [b]{k=second from=first}

      ::: {call=second}
      A caption
      :::

      +++ {carry}

      [c]{k=future}
    DECK
    expect(receive.dig("params", "diagnostics")).to be_empty
    from = request("textDocument/completion", point(5, 18)).map { |item| item["label"] }
    call = request("textDocument/completion", point(7, 10)).map { |item| item["label"] }
    expect(from).to eq(["first"])
    expect(call).to eq(["second"])
  end

  it "completes slide links, files and settings, and stays silent in prose" do
    Dir.mkdir(File.join(@dir, "img"))
    %w[pic.png notes.txt .hidden.png img/a\ b.png].each { |name| File.write(File.join(@dir, name), "") }
    request("initialize")
    text = <<~DECK
      ---
      transition: fade
      ---
      <!-- {"key":"intro"} -->
      # Intro

      Plain 😀 text

      ---

      <!-- {"key":"parse"} -->
      # Parser

      +++ {carry name=answer}

      More
    DECK
    open_document(@uri, text)
    expect(receive.dig("params", "diagnostics")).to be_empty
    complete = lambda do |row, line|
      @version = (@version || 1) + 1
      changed = text.lines.tap { |lines| lines[row] = "#{line}\n" }.join
      send_message("textDocument/didChange", { textDocument: { uri: @uri, version: @version }, contentChanges: [{ text: changed }] })
      request("textDocument/completion", point(row, line.encode("UTF-16LE").bytesize / 2))
    end
    labels = ->(*args) { complete.call(*args).map { |item| item["label"] } }
    expect(labels.call(6, "Plain text")).to eq([])
    expect(labels.call(6, "[x]{")).to include("k", "from")
    links = complete.call(6, "😀 [x](#pa")
    expect(links.map { |item| item.values_at("label", "detail") }).to eq([%w[intro Intro], %w[parse Parser], ["parse/@answer", "Parser"]])
    expect(links.last["textEdit"]).to eq("range" => { "start" => { "line" => 6, "character" => 8 }, "end" => { "line" => 6, "character" => 10 } }, "newText" => "parse/@answer")
    expect(labels.call(6, "![x](")).to eq(["img/", "pic.png"])
    expect(labels.call(6, "![x](img/")).to eq(["img/a%20b.png"])
    expect(labels.call(6, "![x](../")).to eq([])
    expect(labels.call(6, '<!-- {"dim":true,"background":"')).to eq(["img/", "pic.png"])
    expect(labels.call(6, '<!-- {"layout":"columns","widths":"')).to include("2:1", "1:2:1")
    expect([labels.call(1, "logo: "), labels.call(1, "logo: img/"), labels.call(1, "page_numbers: "), labels.call(6, "logo: ")]).to eq([["img/", "pic.png"], ["img/a%20b.png"], %w[true false total], []])
    expect(labels.call(6, "```text {src=no")).to include("notes.txt", "pic.png")
    File.write(File.join(@dir, "sales.csv"), "\uFEFF月,Latte,\"a, b\"\r\n1,2,3\n")
    expect(labels.call(6, "```csv {")).to eq(%w[columns range region src])
    names = complete.call(6, '```csv {src=sales.csv columns="月,La')
    expect(names.map { |item| item["label"] }).to eq(%w[月 Latte])
    expect(names.last["textEdit"]["range"]).to eq("start" => { "line" => 6, "character" => 33 }, "end" => { "line" => 6, "character" => 35 })
    expect([labels.call(6, "```csv {src=../sales.csv columns="), labels.call(6, "```csv {src=none.csv columns="), labels.call(6, "```csv {src=sales.csv columns=")]).to eq([[], [], %w[月 Latte]])
    File.write(File.join(@dir, "sales.csv"), "Month;Latte\n1;2\n")
    expect(labels.call(6, "```csv {src=sales.csv columns=")).to eq(%w[Month Latte])
    expect(labels.call(1, "tr")).to include("transition", "theme")
    expect(labels.call(1, "transition: ")).to eq(%w[cut fade morph])
    Dir.mkdir(File.join(@dir, "components"))
    %w[price-card.html Bad\ name.html notes.txt].each { |name| File.write(File.join(@dir, "components", name), "") }
    names = labels.call(6, "::: {use=")
    expect(names).to include("price-card", "agenda", "arrow", "stopwatch")
    expect(names).not_to include("Bad name", "notes", "use", "slot")
    expect(labels.call(6, "::: {use=agenda ")).to include("k", "tone")
    wall = complete.call(6, "::: {use=code-w").find { |item| item["label"] == "code-wall" }
    expect(wall["textEdit"]).to eq("range" => { "start" => { "line" => 6, "character" => 9 }, "end" => { "line" => 6, "character" => 15 } }, "newText" => "code-wall")
    {
      "+++ {transition=" => %w[cut fade morph], "+++ {carry transition=mo" => %w[cut fade morph], "+++ {name=" => [],
      "[x]{k=a in=" => %w[draw fade none rise], "[x]{k=" => [], "```ruby {title=\"two words" => [], "```ruby {compare=\"" => %w[after before],
      "![x](pic.png){" => %w[fit height width], "![x](pic.png){width=50% fit=" => %w[contain cover fill none scale-down],
      "![x](demo.mp4){" => %w[captions lang play poster], '<!-- {"key":"a","transition":"' => %w[cut fade morph],
      '<!-- {"reveal":' => %w[false true], '<!-- {"dim":' => %w[false true], '<!-- {"section":"' => []
    }.each { |line, expected| expect(labels.call(6, line)).to eq(expected), line }
    expect(labels.call(6, '<!-- {"key":"a","')).to include("section", "transition")
  end

  it "explains a built-in component under the cursor" do
    request("initialize")
    open_document(@uri, "# A\n\n::: {use=compare}\n## B\n\nx\n\n## C\n\ny\n:::\n")
    expect(receive.dig("params", "diagnostics")).to be_empty
    hover = ->(column) { request("textDocument/hover", point(2, column)).dig("contents", "value") }
    expect(hover.call(10)).to start_with("## Compare").and include("{use=compare}", "## Cups").and(satisfy { |text| !text.include?("{use=metric}") })
    expect(hover.call(1)).to include("=> default")
    helps = Suada::Components::STYLES.values.flatten.to_h { |name| [name, Suada::Components.help(name)] }
    expect(helps.select { |_, text| text.nil? || text.include?(".md") }).to be_empty
  end

  it "keeps the outline of a slide while it has an error" do
    request("initialize")
    open_document(@uri, "# One\n\nText\n\n---\n\n# Two\n")
    outline = -> { request("textDocument/documentSymbol", { textDocument: { uri: @uri } }).map { |item| item["name"] } }
    expect(outline.call).to eq(%w[one two])
    send_message("textDocument/didChange", { textDocument: { uri: @uri, version: 2 }, contentChanges: [{ text: "# One\n\n<b>raw</b>\n\n---\n\n# New\n\n---\n\n# Two\n" }] })
    expect(outline.call).to match_array(%w[one new two])
    send_message("textDocument/didChange", { textDocument: { uri: @uri, version: 3 }, contentChanges: [{ text: "# Two\n" }] })
    expect(outline.call).to eq(%w[two])
  end

  it "warns about unsaved text that the slides do not show, unless the lint settings turn the rule off" do
    warnings = ->(message) { message.dig("params", "diagnostics").map { |item| item.values_at("code", "severity") + [item.dig("range", "start", "line")] } }
    open_document(@uri, "# A\n\n| A |\n| --- |\n| 1 | 2 |\n\n<!-- paginate: true -->\n")
    expect(warnings.call(receive)).to contain_exactly(["SU0822", 2, 4], ["SU0817", 2, 6])
    File.write(File.join(@dir, "suada.yml"), "lint:\n  lost-text: off\n")
    send_message("textDocument/didChange", { textDocument: { uri: @uri, version: 2 }, contentChanges: [{ text: "# A\n\n| A |\n| --- |\n| 1 | 2 |\n" }] })
    expect(warnings.call(receive)).to eq([])
  end

  it "proposes one coordinated slide rename across the root, chapter, CSS and edition references" do
    chapter = File.join(@dir, "part.md")
    config = File.join(@dir, "suada.yml")
    css = File.join(@dir, "css", "custom.css")
    Dir.mkdir(File.dirname(css))
    File.write(chapter, "<!-- {\"key\":\"parse\",\"first_step\":\"start\"} -->\n# Parser\n")
    File.write(config, "chapters: [part.md]\neditions:\n  web:\n    purpose: public\n    include: [intro, parse]\n")
    File.write(css, "[data-slide-key=parse] { color: red }")
    open_document(@uri, "<!-- {\"key\":\"intro\"} -->\n# Intro\n\n[Read](#parse/@start)\n")
    expect(receive.dig("params", "diagnostics").map { |item| item["severity"] }).not_to include(1)
    changes = request("textDocument/rename", point(3, 9).merge(newName: "rule")).fetch("changes")
    expect(changes.keys).to match_array([@uri, *[chapter, config, css].map { |path| Suada::LSP.uri(path) }])
    expect(changes.values.flatten.map { |item| item["newText"] }).to eq(["rule"] * 4)
    expect(File.read(config)).to include("intro, parse")
  end

  it "finds a slide name in each form of link, and not in code or footnotes" do
    links = ["[次へ](#plan \"計画\")", "[![A](a.png)](<#plan>)", "[計画\nへ](#plan/2)", "`[x](#plan)`", "[^n]: #plan", "[r]: #plan", "```\n[r]: #plan\n```"]
    text = "<!-- {\"key\":\"plan\"} -->\n# A\n\n#{links.join("\n\n")}\n"
    found = Suada::LSP::Keys.new(text, false).tokens
    expect(found.map { |token| [token.name, text[0...token.start].count("\n")] }).to eq([["plan", 3], ["plan", 5], ["plan", 8], ["plan", 0], ["plan", 14]])
  end

  it "adds a key when a rename starts from a slide without one" do
    apply = lambda do |text, edits|
      starts = text.lines.each_with_object([0]) { |line, sum| sum << (sum.last + line.length) }
      edits.map { |edit| [*edit["range"].values_at("start", "end").map { |at| starts[at["line"]] + at["character"] }, edit["newText"]] }
           .sort.reverse.reduce(text) { |result, (from, to, value)| result[0...from] + value + result[to..] }
    end
    chapter = File.join(@dir, "part.md")
    File.write(chapter, "<!-- {\n  \"layout\": \"center\"\n} -->\n# 付録\n\n[Back](#slide-2)\n")
    File.write(File.join(@dir, "suada.yml"), "chapters: [part.md]\n")
    text = "# Intro\n\n[a](#slide-2) [b](#slide-3) [c](#demo) [d](#demo-2)\n\n---\n\n# 計画\n\n---\n\n<!-- {} -->\n# 詳細\n\n---\n\n# Demo\n\n---\n\n# Demo\n"
    open_document(@uri, "#{text}\n[e](#slide-6)\n")
    receive
    plan = request("textDocument/rename", point(2, 7).merge(newName: "plan")).fetch("changes")
    expect(apply.call(text, plan.fetch(@uri))).to include("[a](#plan) [b](#slide-3)", "---\n\n<!-- {\"key\":\"plan\"} -->\n# 計画\n")
    expect(apply.call(File.read(chapter), plan.fetch(Suada::LSP.uri(chapter)))).to include("[Back](#plan)")
    detail = request("textDocument/rename", point(2, 21).merge(newName: "detail")).fetch("changes")
    expect(apply.call(text, detail.fetch(@uri))).to include("<!-- {\"key\":\"detail\"} -->\n# 詳細")
    appendix = request("textDocument/rename", point(21, 7).merge(newName: "more")).fetch("changes")
    expect(apply.call(File.read(chapter), appendix.fetch(Suada::LSP.uri(chapter)))).to start_with("<!-- {\"key\":\"more\",\n  \"layout\": \"center\"\n} -->")
    send_message("textDocument/rename", point(2, 35).merge(newName: "first"), id: 1)
    expect(receive.dig("error", "message")).to match(/same heading would get the key 'demo'/)
    expect(request("textDocument/rename", point(2, 46).merge(newName: "second")).fetch("changes").fetch(@uri).size).to eq(2)
  end

  it "uses document versions for a rename spanning unsaved edition settings" do
    request("initialize", { capabilities: { workspace: { workspaceEdit: { documentChanges: true } } } })
    open_document(@uri, "<!-- {\"key\":\"intro\"} -->\n# Intro\n")
    expect(receive.dig("params", "diagnostics")).to be_empty
    config = Suada::LSP.uri(File.join(@dir, "suada.yml"))
    open_document(config, "editions:\n  web: { purpose: public, include: [intro] }\n")
    result = request("textDocument/rename", point(0, 15).merge(newName: "start"))
    edits = result.fetch("documentChanges")
    expect(edits.map { |edit| edit["textDocument"] }).to match_array(
      [{ "uri" => @uri, "version" => 1 }, { "uri" => config, "version" => 1 }]
    )
    expect(edits.flat_map { |edit| edit["edits"] }.map { |edit| edit["newText"] }).to eq(["start", "start"])
  end

  it "includes replacement manuscripts and edition stylesheet directories in versioned edits from either side" do
    request("initialize", { capabilities: { workspace: { workspaceEdit: { documentChanges: true } } } })
    config = Suada::LSP.uri(File.join(@dir, "suada.yml"))
    Dir.mkdir(File.join(@dir, "web"))
    replacement = Suada::LSP.uri(File.join(@dir, "web", "intro.md"))
    sheet = File.join(@dir, "web", "theme.css")
    File.write(sheet, "/* saved */")
    css = Suada::LSP.uri(sheet)
    other = File.join(@dir, "web", "other.css")
    File.write(other, "[data-slide-key=intro] { color: red }")
    open_document(@uri, "<!-- {\"key\":\"intro\"} -->\n# Intro\n")
    open_document(config, <<~YAML)
      editions:
        web:
          purpose: public
          include: [intro]
          replace: {intro: web/intro.md}
          css: web
    YAML
    open_document(replacement, "<!-- {\"key\":\"intro\"} -->\n# Reader\n\n[Top](#intro/1)\n")
    open_document(css, "[data-slide-key=intro] { color: blue }")
    [point(0, 15), point(0, 15, replacement), point(0, 17, css)].each do |position|
      edits = request("textDocument/rename", position.merge(newName: "start")).fetch("documentChanges")
      expect(edits.to_h { |e| [e.dig("textDocument", "uri"), [e.dig("textDocument", "version"), e.fetch("edits").size]] })
        .to eq(@uri => [1, 1], config => [1, 2], replacement => [1, 2], css => [1, 1], Suada::LSP.uri(other) => [nil, 1])
    end
  end

  it "rejects a rename that would require editing a replacement outside the project" do
    File.symlink(__FILE__, File.join(@dir, "outside.md"))
    File.write(File.join(@dir, "suada.yml"), "editions:\n  web: {purpose: public, include: [intro], replace: {intro: outside.md}}\n")
    open_document(@uri, "<!-- {\"key\":\"intro\"} -->\n# Intro\n")
    expect(receive.dig("params", "diagnostics")).to be_empty
    send_message("textDocument/rename", point(0, 15).merge(newName: "start"), id: 1)
    expect(receive.dig("error", "message")).to match(/inside the deck/)
  end

  it "checks for collisions with inferred slide keys in another chapter" do
    File.write(File.join(@dir, "part.md"), "# Summary\n")
    File.write(File.join(@dir, "suada.yml"), "chapters: [part.md]\n")
    open_document(@uri, "<!-- {\"key\":\"intro\"} -->\n# Intro\n")
    expect(receive.dig("params", "diagnostics")).to be_empty
    send_message("textDocument/rename", point(0, 15).merge(newName: "summary"), id: 1)
    expect(receive.dig("error", "message")).to include("already exists")
  end
end
