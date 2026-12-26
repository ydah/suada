# frozen_string_literal: true

require "tmpdir"
require "suada"
require "suada/server"

RSpec.describe "preview generations" do
  it "opens only the selected lines of quoted sources, scoped to the current generation" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      snippet = File.join(dir, "example.rb")
      File.write(snippet, "ignored\nvalue\n")
      File.write(path, "# First\n\n```ruby {src=example.rb range=2}\n```\n")
      server = Suada::Server.new(path, :preview, editor: "vscode")
      server.instance_variable_set(:@cache, dir)
      server.send(:publish_preview, Suada.compile(path))
      metadata = JSON.parse(File.read(File.join(dir, "gen-1", "inspect.json")))
      expect(metadata.fetch("origins")).to include(a_hash_including("kind" => "code", "source" => include("file" => "example.rb")))
      expect(metadata.fetch("accepts").fetch("code")).to eq(["code"])
      open_line = lambda do |line, generation|
        res = WEBrick::HTTPResponse.new(WEBrick::Config::HTTP)
        server.send(:open_source, line, res, "example.rb", generation)
        res.status
      end
      expect(Process).to receive(:spawn).once.with("code", "--goto", "#{File.realpath(snippet)}:2", out: File::NULL, err: File::NULL).and_return(42)
      allow(Process).to receive(:detach).with(42)
      expect(open_line.call("1", "1")).to eq(400)
      expect(open_line.call("2", "0")).to eq(400)
      expect(open_line.call("2", "1")).to eq(204)
    end
  end

  it "serves the current and previous slides and drops older generations" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      server = Suada::Server.new(path, :preview)
      server.instance_variable_set(:@cache, dir)
      %w[One Two Three].each do |word|
        File.write(path, "<!-- {\"key\":\"intro\"} -->\n# #{word}\n")
        server.send(:publish_preview, Suada.compile(path))
      end
      get = lambda do |gen|
        req = double(path: "/__suada/gen/#{gen}/slides/000-intro.html")
        res = WEBrick::HTTPResponse.new(WEBrick::Config::HTTP)
        server.send(:serve, req, res)
        [res.status, res.body]
      end
      expect(get.call(3)).to match([200, include("Three")])
      expect(get.call(2)).to match([200, include("Two")])
      expect(get.call(1).first).to eq(404)
    end
  end

  it "reports the affected CSS, slide keys, and manifest separately" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      Dir.mkdir(File.join(dir, "css"))
      css = File.join(dir, "css", "theme.css")
      File.write(path, "# First\n\n---\n\n<!-- {\"key\":\"two\"} -->\n# Second\n")
      File.write(css, "h1 { color: red }")
      server = Suada::Server.new(path, :preview)
      server.instance_variable_set(:@cache, dir)
      publish = lambda do
        server.send(:publish_preview, Suada.compile(path))
        server.instance_variable_get(:@state).status.fetch(:changed)
      end
      publish.call
      File.write(css, "h1 { color: blue }")
      expect(publish.call).to eq(slides: [], css: true, manifest: false, edited: [])
      File.write(path, File.read(path).sub("Second", "Updated"))
      expect(publish.call).to eq(slides: ["two"], css: false, manifest: false, edited: [{ key: "two", step: 1 }])
      File.write(path, File.read(path) + "\n---\n\n# Third\n")
      expect(publish.call.fetch(:manifest)).to be(true)
    end
  end

  it "names the edited step and ignores slides that only moved or were renumbered" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      Dir.mkdir(File.join(dir, "layouts"))
      File.write(File.join(dir, "layouts", "counted.html"), <<~HTML)
        <section><slot name="title" accepts="inline" arity="1"></slot><slot name="body" accepts="blocks" arity="0..*"></slot><p><span data-bind="page"></span> / <span data-bind="total"></span></p></section>
      HTML
      slide = ->(key, body = "Text") { "<!-- {\"key\":\"#{key}\",\"layout\":\"counted\"} -->\n# Title\n\n#{body}\n" }
      server = Suada::Server.new(path, :preview)
      server.instance_variable_set(:@cache, dir)
      session = Suada::Pipeline::Session.new(path, preview: true)
      edited = lambda do |*slides|
        File.write(path, slides.join("\n---\n\n"))
        server.send(:publish_preview, session.compile)
        server.instance_variable_get(:@state).status.dig(:changed, :edited)
      end
      expect(edited.call(slide["one"], slide["two"], slide["three"])).to eq([])
      expect(edited.call(slide["one", "Text\n\nMore"], slide["two"], slide["three"])).to eq([{ key: "one", step: 1 }])
      stepped = slide["two", "Text\n\n+++\n# Title\n\nLater"]
      expect(edited.call(slide["one", "Text\n\nMore"], stepped, slide["three"])).to eq([{ key: "two", step: 2 }])
      expect(edited.call(slide["one", "Text\n\nMore"], stepped, slide["new"], slide["three"])).to eq([{ key: "new", step: 1 }])
      expect(edited.call(stepped, slide["new"], slide["three"])).to eq([])
    end
  end

  it "resolves Alt-clicks on a chapter using that slide's declaration file" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      chapter = File.join(dir, "part.md")
      File.write(path, "# Main\n")
      File.write(chapter, "<!-- {\"key\":\"chapter\"} -->\n# Part\n")
      File.write(File.join(dir, "suada.yml"), "chapters: [part.md]\n")
      server = Suada::Server.new(path, :preview, editor: "vscode")
      server.instance_variable_set(:@cache, dir)
      server.instance_variable_set(:@http, double(config: { Port: 1234 }))
      server.send(:publish_preview, Suada.compile(path))
      req = double(path: "/__suada/source", request_method: "POST", query: { "line" => "2", "key" => "chapter", "gen" => "1" })
      allow(req).to receive(:[]).with("origin").and_return("http://127.0.0.1:1234")
      res = WEBrick::HTTPResponse.new(WEBrick::Config::HTTP)
      expect(Process).to receive(:spawn).with("code", "--goto", "#{File.realpath(chapter)}:2", out: File::NULL, err: File::NULL).and_return(42)
      allow(Process).to receive(:detach).with(42)
      server.send(:serve, req, res)
      expect(res.status).to eq(204)
    end
  end

  it "reports an unexpected publish failure and keeps watching" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, "# First\n")
      server = Suada::Server.new(path, :preview)
      server.instance_variable_set(:@cache, dir)
      state = server.instance_variable_get(:@state)
      calls = 0
      allow(Suada::Emitter::Distribution).to receive(:write).and_wrap_original do |original, *args, **kwargs|
        calls += 1
        raise Errno::ENOSPC if calls == 1

        original.call(*args, **kwargs)
      end
      worker = Thread.new { server.send(:watch_preview) }
      first = state.wait(0, 0, 5)
      expect(first).to include(gen: 0, error: /No space left on device/)
      File.write(path, "# Second\n")
      expect(state.wait(0, first.fetch(:revision), 5)).to include(gen: 1, error: nil)
    ensure
      worker&.kill&.join
    end
  end

  it "keeps the runtime generation for clients which miss the update" do
    state = Suada::Server::PreviewState.new
    state.success(1)
    state.success(2, runtime_generation: 2)
    state.success(3)
    expect(state.status).to include(gen: 3, runtime_generation: 2)
  end

  it "opens only a bounded line of the served deck from a same-origin preview POST" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "a deck.md")
      File.write(path, "# First\n\nparagraph\n")
      server = Suada::Server.new(path, :preview, editor: "vscode")
      server.instance_variable_set(:@http, double(config: { Port: 1234 }))
      origin = "http://127.0.0.1:1234"
      send_request = lambda do |method, source, line|
        req = double(path: "/__suada/source", request_method: method, query: { "line" => line })
        allow(req).to receive(:[]).with("origin").and_return(source)
        res = WEBrick::HTTPResponse.new(WEBrick::Config::HTTP)
        server.send(:serve, req, res)
        res.status
      end
      expect(Process).to receive(:spawn).once.with("code", "--goto", "#{path}:3", out: File::NULL, err: File::NULL).and_return(42)
      allow(Process).to receive(:detach).with(42)
      expect(send_request.call("GET", origin, "3")).to eq(403)
      expect(send_request.call("POST", "https://elsewhere.example", "3")).to eq(403)
      expect(send_request.call("POST", origin, "4")).to eq(400)
      expect(send_request.call("POST", origin, "1;exit")).to eq(400)
      expect(send_request.call("POST", origin, "3")).to eq(204)
    end
  end

  it "opens the location of an error on screen and no other file" do
    Dir.mktmpdir do |dir|
      dir = File.realpath(dir)
      path = File.join(dir, "deck.md")
      %w[deck.md part.md other.md].each { |name| File.write(File.join(dir, name), "# A\n\ntext\n") }
      server = Suada::Server.new(path, :preview, editor: "vscode")
      server.instance_variable_set(:@http, double(config: { Port: 1234 }))
      rows = [["part.md", 3], ["other.md", nil], ["../secret.md", 1]].map { |file, line| { "span" => { "file" => file, "line" => line } } }
      server.instance_variable_get(:@state).failure("broken", rows)
      statuses = [["part.md", "3"], ["other.md", "1"], ["part.md", "2"], ["deck.md", "1"], ["../secret.md", "1"]].map do |file, line|
        req = double(path: "/__suada/source", request_method: "POST", query: { "file" => file, "line" => line })
        allow(req).to receive(:[]).with("origin").and_return("http://127.0.0.1:1234")
        allow(Process).to receive_messages(spawn: 42, detach: nil)
        res = WEBrick::HTTPResponse.new(WEBrick::Config::HTTP)
        server.send(:serve, req, res)
        res.status
      end
      expect(statuses).to eq([204, 204, 400, 400, 422])
      expect(Process).to have_received(:spawn).with("code", "--goto", "#{dir}/part.md:3", any_args).once
      expect(Process).to have_received(:spawn).twice
    end
  end
end
