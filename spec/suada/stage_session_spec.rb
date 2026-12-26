# frozen_string_literal: true

require "suada/server"

RSpec.describe "stage sessions" do
  around do |example|
    Dir.mktmpdir do |dir|
      @root = File.join(dir, ".suada", "runs")
      @deck = Struct.new(:slides, :routes, :edition, :purpose, :step_names, :rendering_digest, :display_digest, :input_digest, :plan_digest, :settings, :path).new(
        %w[intro parse walk detail extra close].map do |key|
          steps = [nil]
          steps += [100, nil] if key == "parse"
          Struct.new(:key, :steps, :settings, :title).new(key, steps.map { |auto| Struct.new(:auto, :html).new(auto, key) }, {skip: %w[detail extra].include?(key)}, key)
        end, {
          "main" => {"slides" => %w[intro parse walk close], "budget" => {"intro" => "1m", "parse" => "3m", "walk" => "3m", "close" => "2m"}},
          "short" => {"slides" => %w[intro parse close], "budget" => {"intro" => "1m", "parse" => "3m", "close" => "2m"}}
        }, "stage", "stage", {"parse" => {"sum" => 3}}, "rendering", "display", "input", "plan", {}, File.join(dir, "deck.md")
      )
      @time = 0
      @id = 0
      example.run
    end
  end

  def start(**opts)
    @stage = Suada::StageSession.new(@deck, clock: -> { @time }, **opts)
    @stage.snapshot
  end

  def send_command(intent, base: @stage.snapshot, id: (@id += 1).to_s, **args)
    @stage.command(base.slice("version", "sessionId", "epoch").merge("commandId" => id, "baseRevision" => base.fetch("revision"), "intent" => intent, **args.transform_keys(&:to_s)))
  end

  it "keeps an exact detour return, cancels auto, and changes only future navigation on route adoption" do
    expect(start.fetch("next")).to include("key" => "parse")
    expect(send_command("next")).to include("key" => "parse", "step" => 1)
    @time = 50
    send_command("detour", key: "detail")
    send_command("detour", key: "extra")
    expect(send_command("return")).to include("key" => "parse", "step" => 1)
    @time = 1_000
    expect(@stage.snapshot["step"]).to eq(1)
    send_command("next")
    send_command("next")
    expect(@stage.snapshot["next"]).to include("key" => "walk")
    changed = send_command("route", route: "short")
    expect(changed).to include("key" => "parse", "step" => 3, "limitMs" => 540_000)
    expect(changed["next"]).to include("key" => "close")
    expect(send_command("next")).to include("key" => "close", "direction" => 0)
    expect(send_command("prev")).to include("key" => "parse", "step" => 3)
    expect(send_command("prev")).to include("key" => "parse", "step" => 1)
    expect(File.exist?(@root)).to be(false)
  end

  it "accepts optional boolean focus zoom and clears it on navigation" do
    start
    ink = {"laser" => nil, "strokes" => []}
    expect(send_command("overlay", overlay: ink).fetch("overlay")).to eq(ink)
    expect { send_command("overlay", overlay: ink.merge("zoom" => "yes")) }.to raise_error(ArgumentError)
    send_command("overlay", overlay: ink.merge("zoom" => true))
    expect(@stage.snapshot(controller: false).dig("overlay", "zoom")).to be(true)
    expect(send_command("next").fetch("overlay")).to eq(ink)
  end

  it "ignores a jump or detour to the current step" do
    initial = start(record_run: true)
    expect(send_command("jump", key: "intro")).to eq(initial)
    expect(send_command("detour", key: "intro")).to eq(initial)
  end

  it "serializes controllers by revision, rejects stale command IDs and hides operator data" do
    initial = start
    first = send_command("next", id: "first")
    expect(send_command("next", base: initial)).to eq(first)
    expect(send_command("next", id: "first")).to eq(first)
    expect(send_command("next", base: first.merge("epoch" => "old"))).to eq(first)
    expect(send_command("blackout")["blackout"]).to be(true)
    @time = 3_000
    expect(@stage.snapshot(controller: false).keys).to contain_exactly("version", "epoch", "revision", "key", "step", "direction", "blackout", "overlay", "ended", "fallback")
    expect(@stage.snapshot["step"]).to eq(1)
    expect { send_command("jump", key: "hidden") }.to raise_error(ArgumentError)
  end

  it "records committed visits using active milliseconds and reports route estimates with a fixed limit" do
    first = start(record_run: true)
    send_command("start")
    @time = 60_000
    send_command("next")
    @time = 100_000
    send_command("jump", key: "parse", step: 3)
    @time = 120_000
    send_command("pause")
    @time = 150_000
    expect(send_command("start")).to include("elapsedMs" => 120_000)
    @time = 450_000
    expect(@stage.snapshot).to include("elapsedMs" => 420_000, "estimateMs" => 300_000, "savingsMs" => {"short" => 180_000})
    send_command("stop")
    dir = File.join(@root, first["sessionId"])
    events = File.readlines(File.join(dir, "events.jsonl")).map { |line| JSON.parse(line) }
    expect(events.map { |event| event["seq"] }).to eq((1..events.size).to_a)
    expect(events.last["atMs"]).to eq(420_000)
    expect(events.select { |entry| entry["kind"] == "move" }.map { |entry| entry["step"] }).to eq([1, 2, 3])
    expect(JSON.parse(File.read(File.join(dir, "meta.json")))["complete"]).to be(false)
  end

  it "resumes under blackout with a stopped clock, a new generation and a valid previous checkpoint" do
    initial = start(recoverable: true)
    send_command("start")
    @time = 10_000
    send_command("jump", key: "parse", step: 3)
    send_command("detour", key: "detail")
    dir = File.join(@root, initial["sessionId"])
    expect(File.exist?(File.join(dir, "events.jsonl"))).to be(false)
    File.write(File.join(dir, "checkpoint.json"), "{")
    @deck.input_digest = "different"
    restored = start(resume: initial["sessionId"])
    expect(restored).to include("blackout" => true, "running" => false, "key" => "parse", "step" => 3, "elapsedMs" => 10_000, "inputChanged" => true)
    expect(restored["epoch"]).not_to eq(initial["epoch"])
    expect(send_command("project")).to include("blackout" => false, "running" => false)
    @deck.display_digest = "changed"
    expect { start(resume: initial["sessionId"]) }.to raise_error(Suada::UsageError, /changed/)
    expect { start(resume: "../") }.to raise_error(Suada::UsageError)
  end

  it "ranks measured section overruns in partial rehearsals by time saved" do
    @deck.settings[:sections] = [{"name" => "Demo", "start" => 0, "end" => 2, "plannedMs" => 0},
                                 {"name" => "End", "start" => 3, "end" => 5, "plannedMs" => 0}]
    start(record_run: true, from: "walk")
    send_command("start")
    @time = 440_000
    send_command("next")
    @time = 590_000
    send_command("stop")
    start
    expect(@stage.history.first["overruns"]).to eq([["End", 30_000], ["Demo", 20_000]])
  end

  it "uses only recent complete matching rehearsals and isolates partial practice" do
    start(record_run: true)
    send_command("start")
    @time = 8_000
    send_command("next")
    send_command("jump", key: "walk")
    send_command("next")
    send_command("stop")
    expect(start["statistics"].fetch("intro")).to include("medianMs" => 8_000, "count" => 1)
    expect(send_command("route", route: "short")["statistics"]).to be_empty
    send_command("detour", key: "detail")
    send_command("route", route: "main")
    expect(send_command("return")["statistics"].fetch("intro")["medianMs"]).to eq(8_000)
    start(record_run: true, from: "walk", limit: "5m")
    expect(@stage.snapshot).to include("key" => "walk", "limitMs" => 300_000)
    send_command("next")
    send_command("stop")
    expect(start["statistics"].fetch("intro")["count"]).to eq(1)
    @deck.plan_digest = "unrelated"
    expect(start["statistics"]).to be_empty
  end

  it "resumes recording after an interrupted log write and closes a partial rehearsal on timer reset" do
    first = start(record_run: true, recoverable: true)
    send_command("start")
    @time = 5_001
    @stage.snapshot
    dir = File.join(@root, first["sessionId"])
    log = File.join(dir, "events.jsonl")
    File.open(log, "a") { |file| file.write('{"seq":3') }
    expect(start(resume: first["sessionId"])).to include("elapsedMs" => 5_001, "running" => false)
    expect(File.readlines(log).map { |line| JSON.parse(line)["seq"] }).to eq([1, 2, 3])
    second = send_command("reset")
    expect(second["sessionId"]).not_to eq(first["sessionId"])
    expect(second).to include("elapsedMs" => 0, "running" => false, "blackout" => true)
    expect(JSON.parse(File.read(File.join(dir, "meta.json")))).to include("complete" => false, "ended" => true)
  end

  it "keeps the last acknowledged checkpoint after a log failure and later moves" do
    first = start(record_run: true, recoverable: true)
    dir = File.join(@root, first["sessionId"])
    path = File.join(dir, "events.jsonl")
    File.rename(path, path + ".saved")
    Dir.mkdir(path)
    expect(send_command("next")["warning"]).to include("Could not update")
    Dir.rmdir(path)
    File.rename(path + ".saved", path)
    send_command("next")
    expect(send_command("next")).to include("key" => "parse", "step" => 3)
    expect(start(resume: first["sessionId"])).to include("key" => "intro", "step" => 1)
  end

  it "resumes only the confirmed log prefix after checkpoint failure" do
    first = start(record_run: true, recoverable: true)
    dir = File.join(@root, first["sessionId"])
    previous = File.join(dir, "previous.json")
    Dir.mkdir(previous)
    expect(send_command("next")["warning"]).to include("Could not update")
    Dir.rmdir(previous)
    send_command("next")
    send_command("next")
    expect(start(resume: first["sessionId"])).to include("key" => "intro", "step" => 1)
    events = File.readlines(File.join(dir, "events.jsonl")).map { |line| JSON.parse(line) }
    expect(events.map { |event| event["kind"] }).to eq(%w[start pause])
  end

  it "uses the original position for a pending short route during a detour" do
    start
    send_command("jump", key: "parse", step: 3)
    send_command("detour", key: "detail")
    expect(send_command("route", route: "short")).to include("pendingRoute" => "short", "route" => "main")
    expect(send_command("return")["next"]).to include("key" => "close")
    expect(send_command("route", route: "main")["next"]).to include("key" => "walk")
  end

  it "previews alternative routes and recalculates the per-section budget without changing the projected position" do
    @deck.settings[:sections] = [{"name" => "Demo", "start" => 0, "end" => 2, "plannedMs" => 0},
                                {"name" => "Wrap", "start" => 3, "end" => 5, "plannedMs" => 0}]
    expect(start["sectionBudget"]).to eq([420_000, 120_000])
    state = send_command("jump", key: "parse", step: 3)
    expect(state.dig("alternatives", "short", "key")).to eq("close")
    expect(state["next"]["key"]).to eq("walk")
    expect(send_command("route", route: "short")).to include("key" => "parse", "step" => 3, "sectionBudget" => [240_000, 120_000])
  end

  it "rejects invalid stage plans before recording" do
    @deck.routes["short"]["slides"] = %w[parse intro]
    expect { start(record_run: true) }.to raise_error(Suada::UsageError, /short/)
    expect(File.exist?(@root)).to be(false)
    @deck.purpose = "public"
    expect { start(route: "main") }.to raise_error(Suada::UsageError, /stage/)
  end
end

RSpec.describe "stage transport" do
  it "translates every text of the rehearsal controls and keeps the scripts intact" do
    words = Suada::Emitter::Static::JAPANESE_STAGE
    scripts = %w[stage.js stage-panel.js].to_h { |name| [name, File.read(File.expand_path("../../lib/suada/assets/#{name}", __dir__))] }
    words.each_key { |word| expect(scripts.values.join).to match(/[">]#{Regexp.escape(word)}(?="| \(| <input| <select|<)/), word }
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      translate = lambda do |text|
        File.write(path, text)
        deck = Suada.compile(path)
        scripts.transform_values { |script| Suada::Emitter::Static.translate(script, deck, words) }
      end
      expect(translate.call("# Plan")).to eq(scripts)
      panel = translate.call("# 計画です").fetch("stage-panel.js")
      expect(panel.scan(/>([A-Z][^<$]*)</).flatten.grep(/[a-z]{2}/)).to eq(["Enter"])
      expect(panel).to include('send("handoff")', 'byId("runs")', '`${"印の位置へ戻る"} ${mark.key}/${mark.step}`')
    end
  end

  it "shows the presenter view of a Japanese deck in Japanese, except for the names of keys" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      words = lambda do |text|
        File.write(path, text)
        server = Suada::Server.new(path, :present)
        server.instance_variable_set(:@cache, File.join(dir, "cache"))
        server.send(:publish_present, Suada.compile(path))
        page = Nokogiri::HTML5(File.read(File.join(dir, "cache", "presenter.html")))
        page.css("style, script").remove
        (page.xpath("//text()").map(&:text) + page.xpath("//@aria-label | //@*[starts-with(name(), 'data-')]").map(&:value)).map(&:strip)
      end
      expect(words.call("# Plan")).to include("Start timer", "End the presentation?")
      left = words.call("# 計画です").grep(/[A-Za-z]{2}/).uniq
      expect(left).to contain_exactly("← / → または Page Up / Page Down", "Home / End", "番号、続けて Enter", "Space", "Escape", "prev", "next")
      expect(File.read(File.join(dir, "cache", "presenter.html"))).to include("[data-pace=over]", 'data-over="超過"')
    end
  end

  it "boots a black standby audience, exposes no controller data and denies viewer writes" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, "# Hello")
      deck = Suada.compile(path)
      stage = Suada::StageSession.new(deck, record_run: true)
      server = Suada::Server.new(path, :rehearse)
      cache = File.join(dir, "cache")
      server.instance_variable_set(:@cache, cache)
      server.instance_variable_set(:@stage, stage)
      server.send(:publish_present, deck)
      expect(File.read(File.join(cache, "present.html"))).to include("data-stage", "class=\"blackout\"")
      http = WEBrick::HTTPServer.new(DoNotListen: true, Port: 1234, Logger: WEBrick::Log.new(File::NULL))
      remote = Suada::RemoteSession.new(http, cache, stage:)
      links = remote.links("http://127.0.0.1:1234")
      request = lambda do |role, method, endpoint|
        url = URI.join(links[role], endpoint).path
        req = WEBrick::HTTPRequest.new(http.config)
        req.parse(StringIO.new("#{method} #{url} HTTP/1.1\r\nHost: 127.0.0.1:1234\r\nOrigin: http://127.0.0.1:1234\r\nContent-Length: 0\r\n\r\n"))
        res = WEBrick::HTTPResponse.new(http.config)
        remote.serve(req, res)
        res
      end
      expect(JSON.parse(request.call(:viewer, "GET", "stage").body)).not_to have_key("sessionId")
      expect(JSON.parse(request.call(:controller, "GET", "stage").body)).to have_key("sessionId")
      expect(request.call(:viewer, "POST", "stage").status).to eq(403)
      expect(request.call(:viewer, "GET", "runs").status).to eq(403)
    ensure
      http&.shutdown
    end
  end
end
