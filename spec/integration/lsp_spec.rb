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
        thread.join(1) || Process.kill("TERM", thread.pid)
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
      return response.fetch("result") if response.key?("id")
    end
  end

  def open_document(uri, text)
    send_message("textDocument/didOpen", { textDocument: { uri:, version: 1, text: } })
  end

  def pos(line, character) = { line:, character: }
  def point(line, character, uri = @uri) = { textDocument: { uri: }, position: pos(line, character) }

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
    expect(receive.dig("params", "diagnostics")).to be_empty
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
end
