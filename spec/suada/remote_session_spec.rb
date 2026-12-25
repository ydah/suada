# frozen_string_literal: true

require "suada/server"
require "stringio"
require "timeout"

RSpec.describe "remote presentation access" do
  around do |example|
    Dir.mktmpdir do |dir|
      @http = WEBrick::HTTPServer.new(DoNotListen: true, Port: 1234, Logger: WEBrick::Log.new(File::NULL))
      @origin = "http://127.0.0.1:1234"
      File.write(File.join(dir, "notes.json"), '{"notes":"speaker cue"}')
      FileUtils.mkdir_p(File.join(dir, "slides"))
      File.write(File.join(dir, "slides/000-one.html"), "<h1>One</h1>")
      @session = Suada::RemoteSession.new(@http, dir)
      links = @session.links(@origin)
      @control = URI(links.fetch(:controller)).path.sub(%r{/[^/]+\z}, "/")
      @viewer = URI(links.fetch(:viewer)).path.sub(%r{/[^/]+\z}, "/")
      example.run
    ensure
      @http&.shutdown
    end
  end

  def request(path, method: "GET", body: "", origin: @origin)
    req = WEBrick::HTTPRequest.new(@http.config)
    req.parse(StringIO.new("#{method} #{path} HTTP/1.1\r\nHost: 127.0.0.1:1234\r\nOrigin: #{origin}\r\nContent-Type: application/json\r\nContent-Length: #{body.bytesize}\r\n\r\n#{body}"))
    res = WEBrick::HTTPResponse.new(@http.config)
    @session.serve(req, res)
    res
  end

  it "serves deck assets with a scoped link and reserves notes, commands and closure for controllers" do
    expect(@viewer).not_to eq(@control)
    %w[/ /present.html /manifest.json /notes.json /slides/000-one.html /__suada/status /__suada/close].each do |path|
      expect(request(path).status).to eq(403)
    end
    expect(request(@viewer + "events").content_type).to eq("text/event-stream")
    expect(request(@viewer + "notes.json").status).to eq(403)
    expect(request(@viewer + "presenter.html").status).to eq(403)
    expect(request(@viewer + "state", method: "POST", body: "{}").status).to eq(403)
    expect(request(@viewer + "close", method: "POST").status).to eq(403)
    expect(request(@control + "close", method: "POST", origin: "http://elsewhere.test").status).to eq(403)
    [@viewer + "slides/000-one.html", @control + "notes.json"].each do |path|
      res = request(path)
      expect(res.status).to eq(200)
      expect(res["Referrer-Policy"]).to eq("no-referrer")
      res.body.close
    end
  end

  it "prints a separately labelled, scannable QR for each short-lived link" do
    output = StringIO.new
    allow($stdout).to receive(:puts) { |line| output.puts(line) }
    @session.announce(1234)
    lines = output.string.lines
    expect(lines.count { |line| line.start_with?("Controller: http://", "Viewer: http://") }).to eq(2)
    expect(lines.any? { |line| line.include?("▀") || line.include?("▄") }).to be(true)
  end

  it "rejects malformed and oversized snapshots without replacing the public state" do
    expect(request(@control + "state", method: "POST", body: "{").status).to eq(400)
    expect(request(@control + "state", method: "POST", body: '{"notes":"private"}').status).to eq(400)
    expect(request(@control + "state", method: "POST", body: " " * (Suada::RemoteSession::MAX_BYTES + 1)).status).to eq(413)
  end

  it "streams state to a connected viewer and replays the latest state on reconnection" do
    payload = {type: "state", sender: "a", revision: 2, key: "one", step: 1, direction: 0,
               timer: {elapsed: 0, since: nil, sections: {}}, overlay: {black: true, laser: nil, strokes: []}}
    payload[:overlay][:zoom] = 2
    expect(request(@control + "state", method: "POST", body: JSON.generate(payload)).status).to eq(400)
    payload[:overlay][:zoom] = true
    messages = Queue.new
    writer = Object.new
    writer.define_singleton_method(:write) { |chunk| messages.push(chunk) }
    stream = Thread.new { request(@viewer + "events").body.call(writer) }
    Timeout.timeout(2) do
      expect(messages.pop).to include("ready")
      expect(request(@control + "state", method: "POST", body: JSON.generate(payload)).status).to eq(204)
      expect(messages.pop).to include('"black":true')
      expect(request(@control + "state", method: "POST", body: JSON.generate(payload.merge(key: "late", revision: 1))).status).to eq(204)
      replay = Thread.new { request(@viewer + "events").body.call(writer) }
      begin
        expect(messages.pop).to include('"key":"one"')
        expect(request(@control + "close", method: "POST").status).to eq(204)
        expect(messages.pop).to include('"type":"end"')
      ensure
        replay.kill.join
      end
    end
  ensure
    stream&.kill&.join
  end
end

RSpec.describe "remote presentation startup" do
  it "binds locally unless the presenter explicitly enables LAN access" do
    Dir.mktmpdir do |dir|
      allow(WEBrick::HTTPServer).to receive(:new) { |config| throw :bound, config.fetch(:BindAddress) }
      path = File.join(dir, "deck.md")
      File.write(path, "# A\n")
      [
        [[:present, false], "127.0.0.1"],
        [[:preview, true], "127.0.0.1"],
        [[:present, true], "0.0.0.0"]
      ].each do |(mode, remote), address|
        expect(catch(:bound) { Suada::Server.run(path, mode:, remote:, open_browser: false) }).to eq(address)
      end
    end
  end
end
