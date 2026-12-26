# frozen_string_literal: true

require "suada/server"
require "stringio"

RSpec.describe "optional stage roles" do
  around do |example|
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, <<~MD)
        <!-- {"key":"intro"} -->
        # Intro

        <!-- secret cue -->

        ---

        <!-- {"key":"appendix"} -->
        # Private detail

        ---

        <!-- {"key":"close"} -->
        # Close
      MD
      File.write(File.join(dir, "suada.yml"), <<~YAML)
        editions:
          stage: {purpose: stage, include: [intro, appendix, close]}
          web: {purpose: public, include: [intro, close]}
      YAML
      @http = WEBrick::HTTPServer.new(DoNotListen: true, Port: 1234, Logger: WEBrick::Log.new(File::NULL))
      @deck = Suada.compile(path, edition: "stage")
      @public = Suada.compile(path, edition: "web")
      @cache = File.join(dir, "cache")
      @stage = Suada::StageSession.new(@deck, limit: "5m")
      @session = Suada::RemoteSession.new(@http, @cache, stage: @stage, team: true, follow: @public)
      @urls = @session.links("http://127.0.0.1:1234")
      example.run
    ensure
      @http&.shutdown
    end
  end

  def request(role, path, method: "GET", body: "", origin: "http://127.0.0.1:1234")
    req = WEBrick::HTTPRequest.new(@http.config)
    url = URI.join(@urls.fetch(role), path).path
    req.parse(StringIO.new("#{method} #{url} HTTP/1.1\r\nHost: 127.0.0.1:1234\r\nOrigin: #{origin}\r\nContent-Type: application/json\r\nContent-Length: #{body.bytesize}\r\n\r\n#{body}"))
    res = WEBrick::HTTPResponse.new(@http.config)
    @session.serve(req, res)
    res
  end

  def issue(role, intent, state = @stage.snapshot)
    body = JSON.generate(state.slice("version", "epoch", "sessionId").merge("commandId" => SecureRandom.hex(8), "baseRevision" => state["revision"], "intent" => intent))
    request(role, "stage", method: "POST", body:)
  end

  it "changes the control generation on handoff and lets the host revoke access" do
    original = @stage.snapshot
    issue(:copresenter, "next")
    expect(@stage.snapshot["key"]).to eq("intro")
    issue(:controller, "handoff")
    expect(@stage.snapshot["epoch"]).not_to eq(original["epoch"])
    issue(:copresenter, "next", original)
    issue(:controller, "next")
    expect(@stage.snapshot["key"]).to eq("intro")
    issue(:copresenter, "next")
    expect(@stage.snapshot["key"]).to eq("appendix")
    issue(:controller, "handoff")
    issue(:copresenter, "next")
    expect(@stage.snapshot["key"]).to eq("appendix")
    expect(request(:copresenter, "runs").status).to eq(403)
    expect(request(:copresenter, "close", method: "POST").status).to eq(403)
    expect(JSON.parse(request(:viewer, "stage").body)).not_to have_key("operator")
  end

  it "limits the timekeeper to the clock and a fixed set of cues" do
    expect(JSON.parse(request(:timekeeper, "timing").body)).to eq({"remainingMs" => 300_000, "running" => false, "cue" => nil})
    expect(request(:timekeeper, "wrap", method: "POST", origin: "http://example.invalid").status).to eq(403)
    expect(request(:timekeeper, "wrap", method: "POST").status).to eq(204)
    expect(@stage.snapshot["cue"]).to eq("wrap")
    expect(@stage.snapshot(controller: false)).not_to have_key("cue")
    %w[notes.json presenter.html manifest.json stage runs close].each { |file| expect(request(:timekeeper, file).status).to eq(403) }
    expect(issue(:timekeeper, "next").status).to eq(403)
  end

  it "shows the timekeeper of a Japanese deck a Japanese page" do
    words = Suada::Emitter::Static::JAPANESE_TIMEKEEPER
    text = ->(html) { html.scan(/(?<=[">])(?:#{Regexp.union(words.to_a.flatten)})(?="|<)/).uniq.sort }
    expect(text.call(request(:timekeeper, "timekeeper.html").body)).to eq(words.keys.sort)
    File.write(@deck.path, "---\nlang: ja\n---\n#{File.read(@deck.path)}")
    @stage = Suada::StageSession.new(Suada.compile(@deck.path, edition: "stage"))
    @session = Suada::RemoteSession.new(@http, @cache, stage: @stage, team: true)
    @urls = @session.links("http://127.0.0.1:1234")
    expect(text.call(request(:timekeeper, "timekeeper.html").body)).to eq(words.values.sort)
  end

  it "keeps the last shared position while the speaker visits an excluded slide" do
    position = -> { JSON.parse(request(:follow, "position").body) }
    expect(position.call).to eq({"key" => "intro", "step" => 1})
    issue(:controller, "next")
    expect(@stage.snapshot["key"]).to eq("appendix")
    expect(position.call).to eq({"key" => "intro", "step" => 1})
    issue(:controller, "next")
    expect(position.call).to eq({"key" => "close", "step" => 1})
    %w[notes.json stage slides/001-appendix.html presenter.html runs].each { |file| expect(request(:follow, file).status).to eq(403) }
    expect(issue(:follow, "prev").status).to eq(403)
    res = request(:follow, "manifest.json")
    expect(JSON.parse(res.body.read)["slides"].map { |s| s["key"] }).to eq(%w[intro close])
    res.body.close
    expect { Suada::RemoteSession.new(@http, @cache, stage: @stage, follow: @deck) }.to raise_error(Suada::UsageError, /public/)
  end

  it "requires explicit LAN and stage opt-in" do
    expect { Suada::Server.new(@deck.path, :present, team: true) }.to raise_error(Suada::UsageError, /remote/)
    expect(Suada::RemoteSession.new(@http, @cache).links("http://host").keys).to eq(%i[controller viewer])
  end
end
