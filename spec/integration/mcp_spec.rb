# frozen_string_literal: true

require "open3"
require "tmpdir"
require "json"
require "socket"
require "io/wait"

RSpec.describe "suada mcp" do
  around do |example|
    Dir.mktmpdir do |dir|
      @workspace = File.join(dir, "slides")
      Dir.mkdir(@workspace)
      @path = File.join(@workspace, "deck.md")
      File.write(@path, "# Hello\n+++ {carry}\n\nWelcome.\n")
      File.write(File.join(dir, "outside.md"), "# Private\n")
      File.symlink(File.join(dir, "outside.md"), File.join(@workspace, "alias.md"))
      example.run
    end
  end

  def request(method, id, params = {})
    { jsonrpc: "2.0", method:, id:, params: }
  end

  def call(name, **arguments)
    request("tools/call", name, { name:, arguments: })
  end

  def run_server(*messages)
    startup = [request("initialize", 1, protocolVersion: "2025-11-25", capabilities: {},
                       clientInfo: { name: "spec", version: "1" }),
               { jsonrpc: "2.0", method: "notifications/initialized" }]
    wire = (startup + messages).map { |msg| msg.is_a?(String) ? msg : JSON.generate(msg) }.join("\n")
    stdout, stderr, status = Open3.capture3(RbConfig.ruby, File.expand_path("../../exe/suada", __dir__),
                                            "mcp", "--root", @workspace, stdin_data: wire + "\n")
    expect(status.exitstatus).to eq(0), stderr
    stdout.lines.map { |line| JSON.parse(line) }
  end

  def content(reply)
    reply.fetch("result").fetch("content").fetch(0)
  end

  it "negotiates stdio MCP, lists tools and returns the packaged syntax and dispatch trace" do
    hello, list, syntax, contracts, trace = run_server(request("tools/list", 2), call("syntax"),
                                                      call("layouts", path: "deck.md"), call("explain", path: "deck.md", key: "hello", step: 2))
    expect(hello.fetch("result")).to include("protocolVersion" => "2025-11-25", "capabilities" => { "tools" => {} })
    expect(list.dig("result", "tools").map { |tool| tool.fetch("name") }).to contain_exactly("check", "lint", "layouts", "syntax", "components", "explain", "render_step", "public_outline", "compare_steps")
    expect(content(syntax).fetch("text")).to eq(File.read(File.expand_path("../../docs/syntax.md", __dir__)))
    expect(JSON.parse(content(contracts).fetch("text")).first.fetch("slots")).to include("name" => "title", "accepts" => "inline", "arity" => "1")
    expect(content(trace).fetch("text")).to include("=> default")
  end

  it "returns an example of every built-in component" do
    _, reply = run_server(call("components"))
    reference = content(reply).fetch("text")
    missing = Suada::Components::STYLES.values.flatten.reject { |name| reference.match?(/\{use=#{name}[ }]/) }
    expect(missing).to be_empty
  end

  it "returns checker diagnostics and exposes layout contracts for a broken deck" do
    File.write(@path, "# Broken\n\nSome <b>HTML</b>.\n")
    _, check, contracts = run_server(call("check", path: "deck.md"), call("layouts", path: "deck.md"))
    report = JSON.parse(content(check).fetch("text"))
    expect(report.fetch("diagnostics").first).to include("code" => "SU0210", "span" => include("file" => "deck.md"))
    expect(JSON.parse(content(contracts).fetch("text")).first.fetch("name")).to eq("default")
  end

  it "keeps serving after protocol errors, bad arguments and paths outside the workspace" do
    _, parse, unknown, args, escape, absolute, link, ping = run_server("{", request("other", 9),
      call("syntax", extra: true), call("check", path: "../outside.md"), call("check", path: @path),
      call("check", path: "alias.md"), request("ping", 8))
    expect([parse, unknown].map { |r| r.dig("error", "code") }).to eq([-32_700, -32_601])
    expect([args, escape, absolute, link]).to all(match(include("result" => include("isError" => true))))
    expect(ping.fetch("result")).to eq({})
  end

  it "captures a layout without fetching CSS resources from another origin" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    TCPServer.open("127.0.0.1", 0) do |other|
      Dir.mkdir(File.join(@workspace, "css"))
      File.write(File.join(@workspace, "css", "theme.css"),
                 ".suada-slide { background-image: url(http://127.0.0.1:#{other.local_address.ip_port}/tile.png) }")
      _, reply = run_server(call("render_step", path: "deck.md", key: "hello", step: 1))
      expect(content(reply)).to include("type" => "image")
      expect(other.wait_readable(0)).to be_nil
    end
  end

  it "reports text that overflows its slide" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    File.write(File.join(@workspace, "long.md"), "# Long\n\n#{"A line of text.\n\n" * 40}")
    _, clean, long, broken = run_server(call("lint", path: "deck.md"), call("lint", path: "long.md"), call("lint", path: "../outside.md"))
    # A failure shows the whole message, such as the reason why Chrome did not start.
    expect(content(clean).fetch("text")).to start_with("{")
    expect(JSON.parse(content(clean).fetch("text")).fetch("diagnostics")).to be_empty
    finding = JSON.parse(content(long).fetch("text")).fetch("diagnostics").first
    expect(finding).to include("message" => /overflow/, "slide_key" => "long", "span" => include("file" => "long.md"))
    expect(broken.dig("result", "isError")).to be(true)
  end

  it "returns PNG data for the selected step and rejects an unknown step" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    _, first, second, missing = run_server(call("render_step", path: "deck.md", key: "hello", step: 1),
      call("render_step", path: "deck.md", key: "hello", step: 2), call("render_step", path: "deck.md", key: "hello", step: 3))
    images = [first, second].map do |reply|
      image = content(reply)
      expect(image).to include("type" => "image", "mimeType" => "image/png")
      bytes = image.fetch("data").unpack1("m0")
      expect(bytes).to start_with("\x89PNG\r\n\x1a\n".b)
      expect(bytes[16, 8].unpack("NN")).to eq([1280, 720])
      bytes
    end
    expect(images.uniq.size).to eq(2)
    expect(missing.dig("result", "isError")).to be(true)
  end
end
