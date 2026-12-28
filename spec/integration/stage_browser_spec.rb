# frozen_string_literal: true

require "suada/server"
require "suada/emitter/static"
require_relative "../support/chrome"
require "timeout"

RSpec.describe "rehearsal and recovery in Chrome" do
  def eventually
    Timeout.timeout(8) { sleep 0.05 until yield }
  end

  def with_server(deck, *args)
    reader, writer = IO.pipe
    cmd = File.expand_path("../../exe/suada", __dir__)
    child = Process.spawn(RbConfig.ruby, cmd, *args, deck, "--edition", "stage", "--no-open", out: writer)
    writer.close
    url = Timeout.timeout(8) { reader.gets }.to_s.strip
    expect(url).to start_with("http://127.0.0.1:")
    yield url
  ensure
    reader&.close
    writer&.close unless writer&.closed?
    if child && !Process.waitpid(child, Process::WNOHANG)
      Process.kill("KILL", child)
      Process.wait(child)
    end
  end

  it "hands control back to the host, sends a cue and lets a public reader rejoin independently" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, %w[opening detail close].map { |key| %Q(<!-- {"key":"#{key}"} -->\n# #{key}) }.join("\n\n---\n\n"))
      File.write(File.join(dir, "suada.yml"), <<~YAML)
        editions:
          stage: {purpose: stage, include: [opening, detail, close]}
          web: {purpose: public, include: [opening, close]}
      YAML
      stage = Suada.compile(path, edition: "stage")
      session = Suada::StageSession.new(stage, limit: "5m")
      cache = File.join(dir, "cache")
      server = Suada::Server.new(path, :rehearse, remote: true, team: true, follow: "web")
      server.instance_variable_set(:@cache, cache)
      server.instance_variable_set(:@stage, session)
      server.send(:publish_present, stage)
      http = WEBrick::HTTPServer.new(Port: 0, BindAddress: "127.0.0.1", AccessLog: [], Logger: WEBrick::Log.new(File::NULL))
      remote = Suada::RemoteSession.new(http, cache, stage: session, team: true, follow: Suada.compile(path, edition: "web"))
      http.mount_proc("/") { |request, response| remote.serve(request, response) }
      urls = remote.links("http://127.0.0.1:#{http.config[:Port]}")
      thread = Thread.new { http.start }
      chrome = Chrome.start(timeout: 8)
      host, co, keeper, reader = %i[controller copresenter timekeeper follow].map do |role|
        chrome.create_page.tap { |page| page.go_to(urls.fetch(role)) }
      end
      eventually { host.evaluate("!!document.querySelector('#handoff:not([hidden])')") }
      keeper.evaluate("document.querySelector('[value=wrap]').click()")
      eventually { host.evaluate("document.querySelector('#team').textContent.includes('Wrap up')") }
      host.evaluate("document.querySelector('#handoff').click()")
      eventually { co.evaluate("document.querySelector('#team')?.textContent.includes('Your turn')") }
      reader.evaluate("document.querySelector('nav button').click()")
      co.keyboard.type(:right)
      eventually { host.evaluate("location.hash") == "#detail" }
      expect(reader.evaluate("location.hash")).to eq("#opening")
      host.evaluate("document.querySelector('#handoff').click()")
      eventually { host.evaluate("document.querySelector('#team').textContent.includes('Your turn')") }
      host.keyboard.type(:right)
      eventually { reader.evaluate("location.hash") == "#close" }
      reader.keyboard.type(:left)
      eventually { reader.evaluate("location.hash") == "#opening" }
      expect(reader.evaluate("document.querySelector('nav button').getAttribute('aria-pressed')")).to eq("false")
      expect(session.snapshot["key"]).to eq("close")
      reader.evaluate("document.querySelector('nav button').click()")
      eventually { reader.evaluate("location.hash") == "#close" }
    ensure
      chrome&.quit
      http&.shutdown
      thread&.join
    end
  end

  it "loads a named step and toggles embedded captions with a keyboard" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, <<~MD)
        <!-- {"key":"demo"} -->
        # Listen

        +++ {carry name=voice}

        ![Speech](clip.wav){captions=ja.vtt lang=ja poster=still.svg}
      MD
      File.write(File.join(dir, "still.svg"), '<svg xmlns="http://www.w3.org/2000/svg" width="300" height="200"></svg>')
      File.binwrite(File.join(dir, "clip.wav"), ["RIFF", 38, "WAVEfmt ", 16, 1, 1, 8000, 8000, 1, 8, "data", 2, 128, 128].pack("a4Va8VvvVVvva4VCC"))
      File.write(File.join(dir, "ja.vtt"), "WEBVTT\n\n00:00.000 --> 00:01.000\nこんにちは\n")
      out = File.join(dir, "index.html")
      Suada::Emitter::Static.single_file(Suada.compile(path), out)
      chrome = Chrome.start(timeout: 8)
      page = chrome.create_page
      page.go_to("file://#{out}#demo/@voice")
      eventually { page.evaluate("window.Suada?.state()?.step") == 2 }
      page.evaluate("window.root = document.querySelector('.suada-host').shadowRoot; true")
      eventually { page.evaluate("root.querySelector('track').readyState") == 2 }
      expect(page.evaluate("root.querySelector('audio').dataset.poster")).to start_with("data:image/svg+xml")
      page.evaluate("root.querySelector('button').focus()")
      page.keyboard.type(:enter)
      eventually { page.evaluate("root.querySelector('track').track.mode") == "disabled" }
      page.keyboard.type(:enter)
      eventually { page.evaluate("root.querySelector('track').track.mode") == "showing" }
    ensure
      chrome&.quit
    end
  end

  it "returns to a named step, recovers behind a curtain, and guards the time for the conclusion" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, <<~MD)
        <!-- {"key":"intro","section":"Talk","time":"6m"} -->
        # Start

        +++ {carry name=question}

        Why?

        ---

        <!-- {"key":"walk"} -->
        # Walk

        ---

        <!-- {"key":"detail","skip":true} -->
        # Appendix

        The operator is associative.

        ---

        <!-- {"key":"close"} -->
        # Conclusion
      MD
      File.write(File.join(dir, "suada.yml"), <<~YAML)
        editions:
          stage:
            purpose: stage
            include: [intro, walk, detail, close]
            routes:
              main:
                slides: [intro, walk, close]
                budget: {intro: 1m, walk: 3m, close: 2m}
              short:
                slides: [intro, close]
                budget: {intro: 1m, close: 2m}
      YAML
      chrome = Chrome.start(timeout: 8)
      page, audience = chrome.create_page, chrome.create_page
      with_server(path, "rehearse", "--recoverable") do |url|
        page.go_to(url)
        audience.go_to(URI.join(url, "present.html").to_s)
        eventually { audience.evaluate("location.hash") == "#intro" }
        2.times do |i| # Caps Lock sends capitals.
          audience.keyboard.type("F")
          eventually { audience.evaluate("!!document.fullscreenElement") == i.zero? }
        end
        audience.keyboard.type(:right)
        eventually { [page, audience].all? { |view| view.evaluate("location.hash") == "#intro/@question" } }
        page.evaluate("document.querySelector('#stage-controls > summary').click()")
        eventually { page.evaluate("document.querySelector('#stage-controls').open") }
        expect(page.at_css("#agenda").text).to include("unmeasured")
        page.at_css("#find-slide").focus
        page.keyboard.type("associative")
        expect(page.evaluate("document.querySelector('#destination').value")).to eq("detail")
        expect(audience.evaluate("location.hash")).to eq("#intro/@question")
        audience.evaluate(<<~JS)
          (() => {
            const fetch = window.fetch;
            window.fetch = (url, options) => {
              if (String(url).includes("detail.html")) {
                window.fetch = fetch;
                window.dropped = true;
                return Promise.reject(new Error("Interrupted slide fetch"));
              }
              return fetch(url, options);
            };
          })()
        JS
        page.evaluate("document.querySelector('#detour').click()")
        eventually { audience.evaluate("window.dropped") }
        eventually { audience.evaluate("location.hash") == "#detail" }
        page.evaluate("document.querySelector('#return').click()")
        eventually { audience.evaluate("location.hash") == "#intro/@question" }
      end
      id = Dir.children(File.join(dir, ".suada", "runs")).first
      with_server(path, "present", "--resume", id) do |url|
        audience.go_to(URI.join(url, "present.html#walk").to_s)
        page.go_to(url)
        eventually { audience.evaluate("location.hash") == "#intro/@question" }
        expect(audience.evaluate("document.querySelector('#stage').classList.contains('blackout')")).to be(true)
        eventually { page.at_css("#project") }
        page.evaluate("document.querySelector('#project').click()")
        eventually { !audience.evaluate("document.querySelector('#stage').classList.contains('blackout')") }
        page.evaluate("document.querySelector('#stage-controls > summary').click()")
        eventually { page.evaluate("document.querySelector('#stage-controls').open") }
        page.evaluate("document.querySelector('#route').value='short'")
        page.evaluate("document.querySelector('#adopt').click()")
        eventually { page.evaluate("document.querySelector('#next .suada-host').dataset.slideKey") == "close" }
        expect(audience.evaluate("location.hash")).to eq("#intro/@question")
        page.command("Page.bringToFront") # Chrome delays each mouse event by five seconds in a hidden tab.
        page.at_css('[data-to="next"]').click
        eventually { audience.evaluate("location.hash") == "#close" }
      end
    ensure
      chrome&.quit
    end
  end
end
