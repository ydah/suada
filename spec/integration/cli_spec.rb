# frozen_string_literal: true

require "open3"
require "tmpdir"
require "suada/browser_output"
require "suada/cli"
require "json"
require "net/http"
require "socket"

RSpec.describe "suada CLI" do
  around do |example|
    Dir.mktmpdir { |dir| @dir = dir; example.run }
  end

  def cli(*args)
    Open3.capture3(RbConfig.ruby, File.expand_path("../../exe/suada", __dir__), *args, chdir: @dir)
  end

  it "takes an argument that starts with a tilde as a file" do
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        File.write("~talk.md", "# A\n")
        expect { expect(Suada::CLI.start(["build", "~talk.md", "-o", "~out"])).to eq(0) }.to output(/built 1 slide/).to_stdout
        expect(File).to exist("./~out/index.html")
        expect { expect(Suada::CLI.start(["check", "~tlak.md"])).to eq(1) }.to output(/did you mean '~talk.md'/).to_stderr
      end
    end
  end

  it "creates a deck and builds a deterministic, notes-free distribution" do
    output, _, status = cli("new", "demo", "--theme", "dark")
    expect([output, status.exitstatus]).to eq(["created demo/\nnext: suada preview demo\n", 0])
    expect(cli("new", "発表 1").first).to end_with("next: suada preview 発表\\ 1\n")
    path = "demo/deck.md"
    expect(cli("build", path, "-o", "first").last.exitstatus).to eq(0)
    expect(cli("build", path, "-o", "second").last.exitstatus).to eq(0)
    manifest = JSON.parse(File.read(File.join(@dir, "first/manifest.json")))
    expect(manifest.fetch("slideCount")).to eq(manifest.fetch("slides").size)
    files = Dir.glob("**/*", base: File.join(@dir, "first")).reject { |f| File.directory?(File.join(@dir, "first", f)) }
    expect(files).to include("index.html", "viewer.js", "motion.js", manifest.fetch("slides").first.fetch("src"))
    expect(files).not_to include("notes.json")
    files.each do |f|
      expect(File.binread(File.join(@dir, "first", f))).to eq(File.binread(File.join(@dir, "second", f)))
    end
  end

  it "writes manifest v2 and explains individual steps" do
    deck = File.expand_path("../fixtures/decks/steps/deck.md", __dir__)
    expect(cli("build", deck).last.exitstatus).to eq(0)
    manifest = JSON.parse(File.read(File.join(@dir, "dist/manifest.json")))
    expect(manifest.fetch("version")).to eq(2)
    expect(manifest.fetch("slides").first).to include("steps" => 2, "transition" => "cut")
    expect(cli("layouts", deck, "--explain", "sum").first).to include("sum/1", "sum/2")
    out, _, status = cli("layouts", deck, "--explain", "sum/2")
    expect(status.exitstatus).to eq(0)
    expect(out).to include("sum/2")
    expect(out).not_to include("sum/1")
    expect(cli("layouts", deck, "--explain", "sum/3").last.exitstatus).to eq(2)
  end

  it "reports invalid commands and missing inputs with distinct exit codes" do
    expect(cli("unknown").last.exitstatus).to eq(2)
    expect(cli("build", "missing.md").last.exitstatus).to eq(1)
  end

  it "suggests the intended name for a typo in a command or deck" do
    expect(cli("bbuild")[1]).to start_with("unknown command: bbuild\ndid you mean 'build'?\n")
    {
      "---\ntranstion: fade\n---\n# A" => "transition", "---\ntheme: drak\n---\n# A" => "dark",
      "<!-- {\"layuot\":\"a\"} -->\n# A" => "layout", "# A\n\n```rubby\nx\n```" => "ruby", "# A\n\n```ruby {fcous=1}\nx\n```" => "focus",
      "# A\n\n::: {use=pipelinee}\n- a\n:::" => "pipeline", "# A\n\n::: {slot=boyd}\ntext\n:::" => "body"
    }.each do |source, name|
      File.write(File.join(@dir, "deck.md"), source)
      expect(cli("check")[1]).to include("help: did you mean '#{name}'?")
    end
    File.write(File.join(@dir, "deck.md"), "<!-- {\"key\":\"intro\"} -->\n# A\n")
    {
      "lint:\n  contarst: off" => "contrast", "lnit: {}" => "lint", "editions:\n  webb: {purpose: public, include: [intro]}" => "webb",
      "editions:\n  web: {purpose: public, includes: [intro]}" => "include", "editions:\n  web: {purpose: public, include: [inrto]}" => "intro"
    }.each do |config, name|
      File.write(File.join(@dir, "suada.yml"), config)
      expect(cli("lint", "--edition", "web")[1]).to include("did you mean '#{name}'?") unless name == "contrast"
      expect(cli("lint")[1]).to include("did you mean '#{name}'?") if name == "contrast"
    end
  end

  it "names the accepted values for a deck setting" do
    { "aspect_ratio: 16:10" => "use one of: 16:9, 4:3", "transition: slide" => "use one of: cut, fade, morph", "breaks: yes" => "use true or false" }.each do |setting, help|
      File.write(File.join(@dir, "deck.md"), "---\n#{setting}\n---\n# A\n")
      expect(cli("check")[1]).to include(" help: #{help}")
    end
  end

  it "reports missing files without Ruby internals, even when RUBYOPT silences warnings" do
    File.write(File.join(@dir, "deck.md"), "# A\n\n![Photo](nope.png)\n")
    _, error, status = Open3.capture3({ "RUBYOPT" => "#{ENV['RUBYOPT']} -W0" }, RbConfig.ruby, File.expand_path("../../exe/suada", __dir__), "check", chdir: @dir)
    expect(status.exitstatus).to eq(1)
    expect(error).to start_with("error: deck.md:3, slide 1 ('a'), step 1: No such file or directory: 'nope.png'\n")
  end

  it "reports an unusable output or browser as a diagnostic, not as a crash" do
    File.write(File.join(@dir, "deck.md"), "# A\n")
    File.write(File.join(@dir, "file"), "")
    expect(cli("build", "-o", "file/out")[1]).to eq("error: file/out: File exists\n help: choose a writable output directory\n")
    expect(cli("new", "file/talk").values_at(1, 2).then { |error, status| [error.lines.first, status.exitstatus] }).to eq(["cannot create file/talk: Not a directory\n", 2])
    env = { "BROWSER_PATH" => File.join(@dir, "missing") }
    _, error, status = Open3.capture3(env, RbConfig.ruby, File.expand_path("../../exe/suada", __dir__), "export", "pdf", "-o", "a.pdf", chdir: @dir)
    expect([error, status.exitstatus]).to match([/\Acould not start Chrome\. Check BROWSER_PATH/, 2])
    expect { Suada::BrowserOutput.save_file(File.join(@dir, "file", "a.pdf")) { nil } }.to raise_error(Suada::BuildError, "File exists")
  end

  it "starts Chrome a second time when it hangs, but not a third time" do
    require "ferrum"
    require "suada/browser_output"
    hang = Ferrum::ProcessTimeoutError.new(20, "")
    browser = instance_double(Ferrum::Browser)
    starts = [hang, browser, hang, hang, browser]
    allow(Ferrum::Browser).to receive(:new) { starts.shift.then { |start| start == hang ? raise(hang) : start } }
    expect(Suada::BrowserOutput.launch_browser(1280, 720)).to be(browser)
    expect { Suada::BrowserOutput.launch_browser(1280, 720) }.to raise_error(Suada::UsageError, /could not start Chrome/)
    expect(starts).to eq([browser])
  end

  it "explains how to wait longer for a slow browser" do
    require "ferrum"
    require "suada/lint"
    File.write(File.join(@dir, "deck.md"), "# A\n")
    deck = Suada.compile(File.join(@dir, "deck.md"))
    allow(Ferrum::Browser).to receive(:new).and_raise(Ferrum::TimeoutError)
    expect { Suada::Lint.run(deck, deck.path) }.to raise_error(Suada::UsageError, /could not start Chrome.*FERRUM_DEFAULT_TIMEOUT/)
    browser = instance_double(Ferrum::Browser, quit: nil)
    allow(browser).to receive(:create_page).and_raise(Ferrum::TimeoutError)
    allow(Ferrum::Browser).to receive(:new).and_return(browser)
    expect { Suada::Lint.run(deck, deck.path) }.to raise_error(Suada::UsageError, /did not respond in time.*FERRUM_DEFAULT_TIMEOUT/)
    allow(browser).to receive(:create_page).and_raise(Ferrum::DeadBrowserError)
    expect { Suada::Lint.run(deck, deck.path) }.to raise_error(Suada::UsageError, /Chrome closed before the command finished/)
    expect(browser).to have_received(:quit).twice
  end

  it "quits a preview at once and quietly while a browser waits for changes" do
    File.write(File.join(@dir, "deck.md"), "# A\n")
    Open3.popen3(RbConfig.ruby, File.expand_path("../../exe/suada", __dir__), "preview", "--no-open", chdir: @dir) do |_, out, error, process|
      url = URI(out.gets.chomp)
      http = Net::HTTP.start(url.host, url.port)
      revision = JSON.parse(http.get("/__suada/status").body).fetch("revision")
      browser = Thread.new { http.get("/__suada/wait?gen=1&rev=#{revision}").code }
      sleep 0.5
      expect(browser).to be_alive
      Process.kill("INT", process.pid)
      expect(process.join(10)&.value&.exitstatus).to eq(0)
      expect(error.read).to be_empty
      expect(browser.value).to eq("204")
    ensure
      Process.kill("KILL", process.pid) if process.alive?
    end
  end

  it "opens deck.md in a directory and reports a missing deck without starting a preview" do
    File.write(File.join(@dir, "deck.md"), "# A\n")
    expect(cli("check", @dir)).to match(["", "", have_attributes(exitstatus: 0)])
    Dir.mkdir(File.join(@dir, "empty"))
    expect(cli("preview", "--no-open", "empty").values_at(1, 2).then { |error, status| [error.lines.first, status.exitstatus] })
      .to eq(["error: empty/deck.md: No such file or directory\n", 1])
    expect(Dir.children(File.join(@dir, "empty"))).to be_empty
  end

  it "reports a port that is already in use" do
    File.write(File.join(@dir, "deck.md"), "# A\n")
    TCPServer.open("127.0.0.1", 0) do |other|
      _, error, status = cli("preview", "--no-open", "--port", other.local_address.ip_port.to_s)
      expect(error).to start_with("cannot listen on port #{other.local_address.ip_port}: ")
      expect(status.exitstatus).to eq(2)
    end
  end

  it "accepts a diagnostic code in lowercase or without its prefix" do
    expect(%w[SU0210 su0210 0210].map { |code| cli("explain", code).first }.uniq).to match([start_with("SU0210\n")])
  end

  it "reports a build error as a versioned JSON diagnostic with its slide location" do
    File.write(File.join(@dir, "deck.md"), "# Talk\n\nRaw <b>text</b>\n")

    out, error, status = cli("build", "--format", "json")

    expect(status.exitstatus).to eq(1)
    expect(out).to be_empty
    expect(JSON.parse(error)).to eq(
      "version" => "suada.diagnostics/1",
      "diagnostics" => [{
        "code" => "SU0210",
        "severity" => "error",
        "span" => { "file" => "deck.md", "line" => 3, "column" => nil, "end_line" => nil, "end_column" => nil },
        "message" => "raw HTML is not allowed: <b>",
        "help" => "write **text**",
        "related" => [],
        "fixes" => [],
        "slide_number" => 1,
        "slide_key" => "talk",
        "step_number" => nil
      }]
    )
  end

  it "checks a deck without writing the distribution" do
    File.write(File.join(@dir, "deck.md"), "# Talk\n")

    out, error, status = cli("check", "--format", "json")

    expect(status.exitstatus).to eq(0)
    expect(out).to be_empty
    expect(JSON.parse(error)).to eq("version" => "suada.diagnostics/1", "diagnostics" => [])
    expect(Dir.children(@dir)).to eq(["deck.md"])
  end

  it "warns about mistakes that need no browser to find, and passes unless a rule is an error" do
    File.write(File.join(@dir, "deck.md"), "# Talk\n\n[Next](#nope) [Last](#nope)\n\n| A |\n| --- |\n| 1 | 2 |\n")
    _, error, status = cli("check", "--format", "json")
    expect(JSON.parse(error).fetch("diagnostics").map { |item| item.values_at("code", "severity") }).to eq([%w[SU0815 warning], %w[SU0822 warning]])
    expect(status.exitstatus).to eq(0)
    File.write(File.join(@dir, "suada.yml"), "lint:\n  broken-link: error\n  lost-text: off\n")
    _, error, status = cli("check")
    expect(error.scan(/^\w+:/)).to eq(["error:"])
    expect(status.exitstatus).to eq(1)
  end

  it "emits GitHub annotations and SARIF at the reported source position" do
    name = "talk,:%.md"
    File.write(File.join(@dir, name), "# Talk\n\nRaw <b>text</b>\n")

    _, github, github_status = cli("check", name, "--format", "github")
    _, sarif, sarif_status = cli("check", name, "--format", "sarif")

    expect(github_status.exitstatus).to eq(1)
    expect(github).to start_with("::error title=SU0210,file=talk%2C%3A%25.md,line=3::raw HTML is not allowed")
    expect(sarif_status.exitstatus).to eq(1)
    report = JSON.parse(sarif)
    expect(report.fetch("version")).to eq("2.1.0")
    result = report.fetch("runs").first.fetch("results").first
    expect(result.fetch("ruleId")).to eq("SU0210")
    expect(result.fetch("locations").first.fetch("physicalLocation")).to include(
      "region" => { "startLine" => 3 },
      "artifactLocation" => { "uri" => "talk%2C%3A%25.md", "uriBaseId" => "%SRCROOT%" }
    )
  end

  it "explains the cause and correction for a diagnostic code" do
    out, _, status = cli("explain", "SU0402")

    expect(status.exitstatus).to eq(0)
    expect(out).to include("SU0402", "Multiple layouts match", '"layout"')
    expect(cli("explain", "SU0813").first).to include("SU0813", "offline", "rebuild")
    expect(cli("explain", "SU0814").first).to include("SU0814", "reserved", "above")
    expect(cli("explain", "SU9999").last.exitstatus).to eq(2)
    expect(cli("explain", "overflow").first).to eq(cli("explain", "SU0801").first)
    expect(cli("explain", "over-flow")[1]).to include("did you mean 'overflow'?")
  end

  it "reports the runtime and optional output tools through doctor" do
    out, _, status = cli("doctor")

    expect(status.exitstatus).to eq(0)
    expect(out).to include("Ruby #{RUBY_VERSION}", "Chrome:", "ffmpeg:", "Fonts:")
    expect(out).to match(/^ferrum: \d.*^rubyzip: \d/m)
  end

  it "says how to install a missing gem and leaves out the usage" do
    path = File.join(@dir, "deck.md")
    File.write(path, "# Talk\n")
    allow(Suada::BrowserOutput).to receive(:require).and_call_original
    allow(Suada::BrowserOutput).to receive(:require).with("ferrum").and_raise(LoadError)
    allow(Suada::CLI).to receive(:require).and_call_original
    %w[ferrum zip].each { |name| allow(Suada::CLI).to receive(:require).with(name).and_raise(LoadError) }

    expect { expect(Suada::CLI.start(["lint", path])).to eq(2) }.to output(
      "this command needs the ferrum gem\nrun gem install ferrum, or add it to your Gemfile if you use Bundler\n"
    ).to_stderr
    expect { Suada::CLI.start(["doctor"]) }.to output(/^ferrum: not found.*gem install ferrum$.*^rubyzip: not found.*gem install rubyzip$/m).to_stdout
  end

  it "shows an output path to use when export has none" do
    expect(Suada::CLI::PATHS.keys).to match_array(Suada::CLI::EXPORTS)
    expect(cli("export", "pdf")[1]).to start_with("export pdf requires -o PATH, such as -o talk.pdf\nUsage:")
    expect(cli("export", "handuot")[1]).to start_with("export handuot requires -o PATH\ndid you mean 'handout'? The built-in formats are bundle, pdf,")
  end

  it "shows how to write a component and names that command in its errors" do
    Suada::Components::STYLES.values.flatten.each do |name|
      expect { expect(Suada::CLI.start(["explain", name])).to eq(0) }.to output(/\A## .*^::: \{use=#{name}[ }]/m).to_stdout
    end
    expect(cli("explain", "brs")[1]).to start_with("unknown code, rule or component: brs\ndid you mean 'bars'?\n")
    { "bars" => "write one Markdown table, as in the example that suada explain bars shows\n", "map" => "as in the example that suada explain map shows\n" }.each do |name, help|
      File.write(File.join(@dir, "deck.md"), "# A\n\n::: {use=#{name}}\n- a\n:::\n")
      expect(cli("check")[1]).to include(help)
    end
  end

  it "understands the names that other tools use for commands and formats" do
    commands = Suada::CLI::SYNONYMS.keys.map { |command| command.split.first }
    expect(commands - Suada::CLI::COMMANDS.keys).to eq([])
    expect(Suada::CLI::SYNONYMS.values.flatten).to match_array((Suada::CLI::SYNONYMS.values.flatten - Suada::CLI::COMMANDS.keys).uniq)
    File.write(File.join(@dir, "talk.md"), "# Talk\n")
    { %w[serve talk.md] => "unknown command: serve\ndid you mean 'suada preview'?\n", %w[pdf talk.md] => "unknown command: pdf\ndid you mean 'suada export pdf'?\n",
      %w[export ppt talk.md] => "export ppt requires -o PATH\ndid you mean 'suada export pptx'? The built-in formats are",
      %w[export html talk.md -o a.html] => "unknown export format: html\ndid you mean 'suada build --single-file talk.html'?\n",
      %w[export Talk.md pdf] => "write the format first, as in suada export pdf Talk.md\n", %w[export PDF talk.md] => "export pdf requires -o PATH, such as",
      %w[export pdf talk.md out.pdf] => "too many arguments for export\nwrite the output after -o, as in -o out.pdf\n",
      %w[check talk.md out] => "too many arguments for check\nUsage" }.each { |args, message| expect(cli(*args)[1]).to start_with(message) }
    expect(cli("build", "talk.md", "--output", "site")[2].exitstatus).to eq(0)
  end

  it "suggests a deck, a command or an output path after a likely mistake" do
    expect(cli("check")[1]).to include("help: check the path, or run suada new talk to create a deck")
    File.write(File.join(@dir, "README.md"), "# Read me\n")
    File.write(File.join(@dir, "my slides.md"), "# Talk\n")
    expect(cli("check")[1]).to include("help: did you mean 'my slides.md'?")
    expect(cli("model")[1]).to include("help: did you mean 'my slides.md'?")
    expect(cli("trace", "a.json", "--key", "a", "-o", "b.md")[1]).not_to include("did you mean")
    expect(cli("my slides.md")[1]).to start_with("'my slides.md' is not a command\nto show this deck, run suada preview my\\ slides.md\n")
    File.write(File.join(@dir, "talk.md"), "# Talk\n")
    expect(cli("check")[1]).to include("help: name a Markdown file, such as my slides.md")
    ["talk", "tolk.md", "../#{File.basename(@dir)}/talk"].each { |path| expect(cli("check", path)[1]).to match(%r{did you mean '(\.\./.+/)?talk\.md'}) }

    { %w[pdf a.pptx] => "export pdf does not write a .pptx file\nuse a path such as -o talk.pdf, or run suada export pptx\n",
      %w[png a.png] => "export png writes a directory of images\nuse a path such as -o images\n" }.each do |(kind, out), message|
      error, status = cli("export", kind, "talk.md", "-o", out).last(2)
      expect([error, status.exitstatus]).to match([start_with(message), 2])
    end
    expect(Dir.children(@dir)).to contain_exactly("README.md", "my slides.md", "talk.md")
  end

  it "never exports over a manuscript, but updates an earlier export without an extension" do
    %w[deck.md talk.md].each { |name| File.write(File.join(@dir, name), "# #{name}\n") }
    [%w[pdf -o talk.md], %w[pptx -o talk.md], %w[handout -o talk.md], %w[pptx -o a.pptx --report talk.md]].each do |args|
      _, error, status = cli("export", *args)
      expect([args, status.exitstatus, File.read(File.join(@dir, "talk.md"))]).to eq([args, 2, "# talk.md\n"]), error
    end
    expect(cli("export", "pdf", "-o", "talk.md")[1]).to start_with("output is an existing file of another kind: talk.md\nuse a path such as talk.pdf\n")
    earlier = File.join(@dir, "talk")
    File.write(earlier, "%PDF-1.4")
    expect { Suada::CLI.keep_other_file(earlier, "%PDF", "talk.pdf") }.not_to raise_error
    expect(cli("build", "--single-file", "-o", "a.html")[1]).to start_with("missing argument: --single-file\n")
  end

  it "lists every command with a summary and keeps the list out of a typing error" do
    expect(Suada::CLI::SUMMARIES.keys).to match_array(Suada::CLI::COMMANDS.keys)
    expect(cli.first.scan(/^  (\S+)  +\S/).flatten).to eq(Suada::CLI::SUMMARIES.keys)
    expect(cli("previeww")[1]).to eq("unknown command: previeww\ndid you mean 'preview'?\nrun suada help to list the commands\n")
  end

  it "snapshots ranked dispatch and reports slides whose selected layout changes" do
    File.write(File.join(@dir, "deck.md"), "---\ndispatch: ranked\n---\n# Talk\n")
    layouts = File.join(@dir, "layouts")
    Dir.mkdir(layouts)
    markup = '<section data-priority="%s"><slot name="title" accepts="inline" arity="1"></slot></section>'
    File.write(File.join(layouts, "original.html"), format(markup, 0))
    File.write(File.join(layouts, "alternative.html"), format(markup, -1))
    expect(cli("layouts", "--diff").values_at(1, 2)).to match([/run suada layouts --snapshot first/, have_attributes(exitstatus: 2)])
    expect(cli("layouts", "--snapshot").last.exitstatus).to eq(0)
    expect(cli("layouts", "--diff").last.exitstatus).to eq(0)

    File.write(File.join(layouts, "alternative.html"), format(markup, 10))
    out, _, status = cli("layouts", "--diff")
    expect(status.exitstatus).to eq(1)
    expect(out).to include("talk/1: original -> alternative")
  end

  it "preflights external resources without loading them in Chrome" do
    File.write(File.join(@dir, "deck.md"), "# Venue\n")
    FileUtils.mkdir_p(File.join(@dir, "css"))
    File.write(File.join(@dir, "css", "theme.css"), ".suada-slide {background-image:url(https://example.invalid/image.png)}")

    _, error, status = cli("preflight", "--screen", "800x600", "--format", "json")

    expect(status.exitstatus).to eq(1)
    codes = JSON.parse(error).fetch("diagnostics").map { |report| [report.fetch("code"), report.fetch("severity")] }
    expect(codes).to eq([["SU0810", "warning"], ["SU0811", "error"], ["SU0812", "warning"]])
  end

  it "migrates code-point columns once and can preview the changes without editing" do
    path = File.join(@dir, "deck.md")
    original = "# Code\n\n``` {glyphs mark-a='1:3'}\ne\u0301x\n```\n"
    File.write(path, original)

    out, _, status = cli("migrate", "--dry-run", "--notes", "step")
    expect(status.exitstatus).to eq(0)
    expect(out).to include("syntax_version: 1", "notes: step", "mark-a='1:2'")
    expect(File.read(path)).to eq(original)
    expect(cli("migrate", "--notes", "step").last.exitstatus).to eq(0)
    expect(cli("migrate").last.exitstatus).to eq(0)
    expect(File.read(path)).to eq(out)
    expect(cli("check").last.exitstatus).to eq(0)
  end

  it "writes public transition plans in an opt-in v3 manifest" do
    path = File.join(@dir, "deck.md")
    File.write(path, "# [Title]{k=heading}\n\n<!-- Private speaker note -->\n\n+++\n\n# [Second]{k=heading}\n")
    expect(cli("build", "--manifest-version", "3").last.exitstatus).to eq(0)
    raw = File.read(File.join(@dir, "dist/manifest.json"))
    manifest = JSON.parse(raw)

    expect(manifest).to include("version" => 3, "notesVersion" => 1)
    expect(manifest.fetch("plans").fetch("title").fetch(1).fetch("persist")).to include("heading")
    expect(raw).not_to include("Private speaker note")
    expect(cli("build", "--manifest-version", "3").last.exitstatus).to eq(0)
    expect(File.read(File.join(@dir, "dist/manifest.json"))).to eq(raw)
  end

  it "explains layout selection and checks private content before running a publisher" do
    File.write(File.join(@dir, "deck.md"), "# Talk\n\n<!-- private speaker note -->\n\n<!-- remember the closing question -->\n")
    expect(cli("build").last.exitstatus).to eq(0)
    explanation, _, status = cli("layouts", "--explain", "talk")
    expect(status.exitstatus).to eq(0)
    expect(explanation).to include("default")
    expect(cli("publish", "--", RbConfig.ruby, "-e", "exit 7").last.exitstatus).to eq(7)
    File.write(File.join(@dir, "dist/leak.txt"), "private speaker note")
    expect(cli("publish", "--", RbConfig.ruby, "-e", "exit 7").last.exitstatus).to eq(1)
  end

  it "publishes when a short speaker note also appears in slide content" do
    File.write(File.join(@dir, "deck.md"), "# 質疑応答の時間です\n\n<!-- 質疑応答の時間です -->\n")
    expect(cli("build").last.exitstatus).to eq(0)
    expect(cli("publish", "--", RbConfig.ruby, "-e", "exit 7").last.exitstatus).to eq(7)
  end

  it "reports source lines for whole speaker notes and their paragraphs" do
    File.write(File.join(@dir, "deck.md"), <<~MARKDOWN)
      # Opening

      <!-- an earlier speaker note -->

      ---

      # Talk

      +++

      # Follow-up

      <!-- private briefing

           for tomorrow -->
    MARKDOWN
    expect(cli("build").last.exitstatus).to eq(0)
    expect(cli("publish", "--", RbConfig.ruby, "-e", "exit 7").last.exitstatus).to eq(7)
    File.binwrite(File.join(@dir, "dist/leak.txt"), "\xFFprivate   briefing\tfor\n\ttomorrow")

    _, error, status = cli("publish", "--", RbConfig.ruby, "-e", "exit 7")
    expect(status.exitstatus).to eq(1)
    expect(error).to include("dist/leak.txt", "deck.md:13")
    expect(error).not_to include("private briefing", "for tomorrow")

    File.write(File.join(@dir, "dist/leak.txt"), "for tomorrow")
    _, error, status = cli("publish", "--", RbConfig.ruby, "-e", "exit 7")
    expect(status.exitstatus).to eq(1)
    expect(error).to include("dist/leak.txt", "deck.md:15")
    expect(error).not_to include("for tomorrow")
  end
end
