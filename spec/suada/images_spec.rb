# frozen_string_literal: true

require "suada/cli"
require "suada/migration"
require "webrick"

RSpec.describe Suada::Migration::Images do
  around { |example| Dir.mktmpdir { |dir| (@dir = dir) && example.run } }

  before do
    @requests = []
    @server = WEBrick::HTTPServer.new(Port: 0, BindAddress: "127.0.0.1", AccessLog: [], Logger: WEBrick::Log.new(File::NULL))
    @server.mount_proc("/") do |request, response|
      @requests << request.path
      type, body = { "/a (1).png" => ["image/png", "png"], "/photo" => ["image/jpeg", "jpg"], "/raw.svg" => ["text/plain", "<svg/>"], "/page.png" => ["text/html", "no"] }[request.path]
      if request.path.start_with?("/move") then response.set_redirect(WEBrick::HTTPStatus::Found, request.path == "/move" ? "/photo" : "/move-again")
      elsif type then response.content_type, response.body = type, body
      else response.status = 404
      end
    end
    @thread = Thread.new { @server.start }
    @url = "http://127.0.0.1:#{@server.config[:Port]}"
  end

  after do
    @server.shutdown
    @thread.join
  end

  it "saves each image once, with the type that the server names" do
    text = "---\nlogo: \"#{@url}/raw.svg\"\n---\n\n<!-- {\"background\":\"#{@url}/photo?w=1\",\"dim\":true} -->\n# A\n\n![x](#{@url}/a%20(1).png) ![y](#{@url}/a%20(1).png){width=9px} ![z](#{@url}/move \"T\") ![s](#{@url}/raw.svg)\n"
    result, saved, failed = described_class.download(text, @dir)
    expect(failed).to eq({})
    expect(saved.map { |path| path.sub(/-\h{8}\./, ".") }).to eq(%w[images/raw.svg images/photo.jpg images/a-20-1.png images/move.jpg])
    expect(result).to eq("---\nlogo: \"#{saved[0]}\"\n---\n\n<!-- {\"background\":\"#{saved[1]}\",\"dim\":true} -->\n# A\n\n![x](#{saved[2]}) ![y](#{saved[2]}){width=9px} ![z](#{saved[3]} \"T\") ![s](#{saved[0]})\n")
    expect(File.binread(File.join(@dir, saved[2]))).to eq("png")
    count = @requests.size
    expect(described_class.download(text, @dir).first).to eq(result)
    expect(@requests.size).to eq(count)
  end

  it "keeps the addresses in code and those that give no image" do
    text = "`![a](#{@url}/photo)`\n\n```md\n![a](#{@url}/photo)\n```\n\n![b](#{@url}/none.png) ![c](#{@url}/page.png) ![d](#{@url}/move-again) ![e](http://127.0.0.1:1/a.png)\n"
    result, saved, failed = described_class.download(text, @dir)
    expect([result, saved]).to eq([text, []])
    expect(failed.values).to match([/404/, %r{not a PNG.*text/html}, /too often/, /refused/i])
    expect(Dir.children(@dir)).to eq([])
  end

  it "saves the images of a deck by hand, as the error for them says" do
    path = File.join(@dir, "deck.md")
    ["logo: #{@url}/raw.svg", "logo: '#{@url}/raw.svg'"].each do |logo|
      File.write(path, "---\n#{logo}\n---\n<!-- { \"background\" : \"#{@url}/photo\" } -->\n# A\n\n[![x](#{@url}/a%20(1).png)](https://example.com)\n")
      expect(Suada.diagnostics(path).first.help).to start_with("run suada migrate FILE --download")
      expect { expect(Suada::CLI.start(["migrate", path, "--download"])).to eq(0) }.to output(/^3 images from the Web/).to_stdout
      expect(File.read(path)).not_to include(@url)
      expect(File.read(path)).to match(%r{^logo: '?images/raw-\h{8}\.svg'?$})
    end
  end

  it "changes only the addresses in a chapter" do
    File.write(File.join(@dir, "suada.yml"), "chapters: [parts/one.md]\n")
    File.write(File.join(@dir, "deck.md"), "# A\n")
    chapter = File.join(@dir, "parts", "one.md")
    Dir.mkdir(File.dirname(chapter))
    File.write(chapter, "# B\n\n![x](#{@url}/photo)\n")
    expect(Suada.diagnostics(File.join(@dir, "deck.md")).map(&:file)).to eq([chapter])
    expect { expect(Suada::CLI.start(["migrate", chapter, "--download"])).to eq(0) }.to output(/^1 image from the Web/).to_stdout
    expect(File.read(chapter)).to match(%r{\A# B\n\n!\[x\]\(images/photo-\h{8}\.\w+\)\n\z})
    expect(Suada.diagnostics(File.join(@dir, "deck.md"))).to be_empty
  end

  it "downloads the images of a converted deck from the command line" do
    path = File.join(@dir, "slides.md")
    File.write(path, "# A\n\n<img src=\"#{@url}/photo\">\n\n---\n\n# B\n\n![](#{@url}/none.png)\n")
    out = File.join(@dir, "deck.md")
    expect { expect(Suada::CLI.start(["migrate", path, "--from", "slidev", "-o", out, "--download"])).to eq(0) }
      .to output(%r{^1 image from the Web in images/$}).to_stdout.and output(/could not download .*none\.png: the server answered 404/).to_stderr
    expect(File.read(out)).to match(%r{!\[\]\(images/photo-\h{8}\.jpg\)})
    expect { expect(Suada::CLI.start(["migrate", path, "--dry-run", "--download"])).to eq(2) }.to output(/choose --dry-run or --download/).to_stderr
  end
end
