# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe "project plugins" do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      @path = File.join(dir, "deck.md")
      example.run
    end
  end

  def deck(names, markdown)
    File.write(@path, "---\nplugins: #{names}\n---\n# Demo\n\n#{markdown}\n")
    Suada.compile(@path)
  end

  it "renders QR fences into reproducible local image assets with an accessible label" do
    markdown = "```qr {alt='Conference link'}\nhttps://example.org\n```"
    output = deck("qr", markdown)
    expect(output.slides.first.html).to include('alt="Conference link"')
    expect(output.assets.keys).to eq(deck("qr", markdown).assets.keys)
    expect(File.read(output.assets.values.first)).to include("<svg", "<path")
  end

  it "keeps generated images in the project cache when the fence is in a nested chapter" do
    Dir.mkdir(File.join(@dir, "chapters"))
    File.write(File.join(@dir, "suada.yml"), "chapters: [chapters/qr.md]\n")
    File.write(File.join(@dir, "chapters/qr.md"), "# Links\n\n```qr\nhttps://example.org\n```\n")
    output = deck("qr", "Introduction")
    expect(output.assets.values.fetch(0)).to start_with(File.join(@dir, ".suada/cache/"))
  end

  it "restricts recorded Ruby output to an explicit run fence" do
    runtime = File.join(@dir, "ruby.wasm")
    File.binwrite(runtime, "\0asm")
    old = ENV["SUADA_RUBY_WASM"]
    ENV["SUADA_RUBY_WASM"] = runtime
    markdown = "```ruby {run recorded='42'}\nputs 42\n```"
    expect(deck("ruby-wasm", markdown).slides.first.html).to include('data-ruby-recorded="42"')
    expect { deck("ruby-wasm", markdown.sub("run ", "")) }.to raise_error(Suada::BuildError, /run/)
  ensure
    ENV["SUADA_RUBY_WASM"] = old
  end

  it "cancels a pending run and resets to a fresh state after showing the recording" do
    old = ENV["SUADA_RUBY_WASM"]
    skip "set SUADA_BROWSER_TEST=1" unless ENV["SUADA_BROWSER_TEST"] == "1"
    require "suada/browser_output"
    runtime = File.join(@dir, "ruby.wasm")
    File.binwrite(runtime, "\0asm")
    ENV["SUADA_RUBY_WASM"] = runtime
    rendered = deck("ruby-wasm", "```ruby {run recorded='42'}\nputs 42\n```")
    Suada::BrowserOutput.with_distribution(rendered, 1280, 720) do |page, _, single|
      page.go_to(single)
      expect(page.evaluate(<<~JS)).to eq(["Recorded result: 42", false, ""])
        async () => {
          for (let i = 0; i < 100 && !window.suadaTimeline; i++) await new Promise(r => setTimeout(r, 20));
          const root = window.__suadaShadowRoots[0];
          const [run, recorded, reset] = root.querySelectorAll('button');
          const output = root.querySelector('output');
          run.click();
          recorded.click();
          await new Promise(r => setTimeout(r, 100));
          const fallback = output.textContent;
          reset.click();
          return [fallback, run.disabled, output.textContent];
        }
      JS
    end
  ensure
    ENV["SUADA_RUBY_WASM"] = old
  end

  it "requires operator trust for third party gems and rejects paths" do
    expect { deck("probe", "text") }.to raise_error(Suada::BuildError, /SUADA_TRUSTED_PLUGINS/)
    expect { deck("../probe", "text") }.to raise_error(Suada::BuildError, /plugin name/)
  end
end

RSpec.describe "official plugin renderers" do
  it "renders a Mermaid flowchart and reuses its offline image" do
    skip "set SUADA_MERMAID_JS and SUADA_BROWSER_TEST=1" unless ENV["SUADA_BROWSER_TEST"] == "1" && ENV["SUADA_MERMAID_JS"]
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, "---\nplugins: mermaid\n---\n# Demo\n\n```mermaid {alt='Process'}\nflowchart LR\n  A[Start] --> B[Finish]\n```\n")
      deck = Suada.compile(path)
      svg = File.read(deck.assets.values.fetch(0))
      expect(svg).to include("Start", "Finish", "<path")
      expect(svg).not_to match(/<(?:foreignObject|script|style)\b/)
      expect(Suada.compile(path).assets.keys).to eq(deck.assets.keys)
      Dir.mktmpdir do |fresh|
        copy = File.join(fresh, "deck.md")
        FileUtils.cp(path, copy)
        expect(Suada.compile(copy).assets.keys).to eq(deck.assets.keys)
      end
    end
  end

  it "runs a Ruby example in an offline single-file viewer only after a click" do
    skip "set SUADA_RUBY_WASM and SUADA_BROWSER_TEST=1" unless ENV["SUADA_BROWSER_TEST"] == "1" && ENV["SUADA_RUBY_WASM"]
    require "suada/browser_output"
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, "---\nplugins: ruby-wasm\n---\n# Demo\n\n```ruby {run}\nputs 6 * 7\nputs ENV.empty?\nputs File.exist?('/etc/passwd')\n```\n")
      deck = Suada.compile(path)
      manifest = Suada::Manifest.for(deck)
      expect(manifest[:plugins].first[:integrity]).to start_with("sha256-")
      out = File.join(dir, "talk.html")
      Suada::Emitter::Static.single_file(deck, out)
      browser = Suada::BrowserOutput.launch_browser(1280, 720)
      begin
        page = browser.create_page
        page.go_to("file://#{out}")
        script = <<~JS
          async function() {
            for (let i = 0; i < 100 && !window.__suadaShadowRoots?.length; i++) await new Promise(r => setTimeout(r, 50));
            const root = window.__suadaShadowRoots?.[0];
            if (!root) throw Error(document.querySelector("#error").textContent || "Viewer failed to mount");
            const output = root.querySelector("output.slot-output");
            const before = output.textContent;
            root.querySelector("button").click();
            for (let i = 0; i < 150 && !output.textContent; i++) await new Promise(r => setTimeout(r, 50));
            return [before, output.textContent];
          }
        JS
        expect(page.evaluate(script)).to eq(["", "42\ntrue\nfalse\n"])
      ensure
        browser.quit
      end
    end
  end
end

RSpec.describe "installed third-party plugins" do
  around do |example|
    require "rubygems/package"
    require "rubygems/installer"
    require "open3"
    Dir.mktmpdir do |dir|
      @dir = dir
      fixture = File.expand_path("../fixtures/plugins/suada-plugin-cards", __dir__)
      @gems = File.join(dir, "gems")
      package = File.join(dir, "cards.gem")
      Dir.chdir(fixture) do
        spec = Gem::Specification.load("suada-plugin-cards.gemspec")
        Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) do
          Gem::Package.build(spec, true, false, package)
          Gem::Installer.at(package, install_dir: @gems, ignore_dependencies: true, wrappers: false).install
        end
      end
      example.run
    end
  end

  def cli(*args)
    env = { "RUBYOPT" => nil, "RUBYLIB" => nil, "GEM_PATH" => [@gems, *Gem.path].join(File::PATH_SEPARATOR), "SUADA_TRUSTED_PLUGINS" => "cards" }
    Bundler.with_unbundled_env do
      Open3.capture3(env, RbConfig.ruby, File.expand_path("../../exe/suada", __dir__), *args, chdir: @dir)
    end
  end

  it "honors capabilities and excludes private plugin assets from the public edition" do
    path = File.join(@dir, "deck.md")
    File.write(path, "---\nplugins: cards\n---\n<!-- {\"key\":\"intro\"} -->\n# Cards\n")
    File.write(File.join(@dir, "suada.yml"), "editions:\n  web: {purpose: public, include: [intro]}\n")
    out = File.join(@dir, "public")
    _, err, status = cli("build", path, "--edition", "web", "-o", out)
    expect(status.success?).to be(true), err
    names = Dir.children(File.join(out, "assets"))
    expect(names).to include(a_string_ending_with("-cards.js"), a_string_ending_with("-icon.txt"))
    expect(names).not_to include(a_string_ending_with("-private.txt"))
    _, err, status = cli("export", "video", path, "--edition", "web", "-o", File.join(@dir, "talk.mp4"))
    expect(status.exitstatus).to eq(1)
    expect(err).to match(/cards.*video/)
  end

  it "checks a packaged plugin through normal, reduced, static and embedded rendering" do
    skip "set SUADA_BROWSER_TEST=1" unless ENV["SUADA_BROWSER_TEST"] == "1"
    path = File.join(@dir, "deck.md")
    File.write(path, "---\nplugins: cards\ntransition: flip\n---\n# Start\n\n---\n\n# End\n")
    stdout, err, status = cli("plugin-test", path)
    expect(status.success?).to be(true), err
    report = JSON.parse(stdout)
    expect(report.fetch("checks")).to eq("normal" => true, "reduced" => true, "static" => true, "single-file" => true)
    expect(report.fetch("versions")).to include("cards" => "1.0.0")
  end

  it "detects a missing print fallback even if the page count and slide titles still match" do
    skip "set SUADA_BROWSER_TEST=1" unless ENV["SUADA_BROWSER_TEST"] == "1"
    path = File.join(@dir, "deck.md")
    File.write(path, "---\nplugins: cards\n---\n# Start\n\n::: {card=Unit}\nImportant content\n:::\n")
    Dir.mkdir(File.join(@dir, "css"))
    File.write(File.join(@dir, "css", "print.css"), "@media print { .slot-body { display: none } }")
    stdout, err, status = cli("plugin-test", path)
    expect(status.exitstatus).to eq(1), err
    expect(JSON.parse(stdout).fetch("checks")).to eq("normal" => true, "reduced" => true, "static" => false, "single-file" => true)
  end

  it "loads the installed entry point, sanitizes permitted HTML and emits a transformed model through a custom backend" do
    path = File.join(@dir, "deck.md")
    FileUtils.mkdir_p(File.join(@dir, "layouts"))
    File.write(File.join(@dir, "layouts", "custom.html"), '<section><slot name="title" accepts="inline" arity="1"></slot><slot name="body" accepts="card" arity="1..*"></slot></section>')
    File.write(path, <<~MD)
      ---
      plugins: cards
      trusted_html: cards
      transition: flip
      ---
      # Cards

      ::: {card=Unit}
      A & B
      :::

      ```card
      <em title="label" onclick="unexpected()">Checked</em><x><script>unwanted</script></x>
      ```
    MD
    out = File.join(@dir, "cards.json")
    _, stderr, status = cli("export", "cards", path, "-o", out)
    expect(status.success?).to be(true), stderr
    model = JSON.parse(File.read(out))
    expect(model.dig("settings", "cards")).to be(true)
    expect(model.dig("slides", 0, "steps", 0, "transition")).to eq("flip")
    expect(File.read(out)).to include("Unit: A & B", "Checked", "label")
    expect(File.read(out)).not_to include("onclick", "unwanted")
    File.write(path, File.read(path).sub("trusted_html: cards\n", ""))
    _, stderr, status = cli("check", path)
    expect(status.exitstatus).to eq(1)
    expect(stderr).to include("raw HTML requires trusted_html")
    File.write(path, "---\nplugins: cards\n---\n# Cards\n\n- a list\n")
    _, stderr, status = cli("check", path)
    expect(status.exitstatus).to eq(1)
    expect(stderr).to include("accepts card, but got list")
  end

  it "loads an integrity-checked ES module and plays its transition" do
    skip "set SUADA_BROWSER_TEST=1" unless ENV["SUADA_BROWSER_TEST"] == "1"
    require "suada/browser_output"
    path = File.join(@dir, "deck.md")
    File.write(path, "---\nplugins: cards\ntransition: flip\n---\n# First\n---\n# Second\n")
    html = File.join(@dir, "slides.html")
    _, stderr, status = cli("build", path, "--single-file", html)
    expect(status.success?).to be(true), stderr
    browser = Suada::BrowserOutput.launch_browser(1280, 720)
    begin
      page = browser.create_page
      page.go_to("file://#{html}")
      result = page.evaluate(<<~JS)
        async function() {
          for (let i = 0; i < 100 && !window.__suadaShadowRoots?.length; i++) await new Promise(r => setTimeout(r, 20));
          await window.Suada.navigate("next");
          const root = window.__suadaShadowRoots[0];
          return [root.host.dataset.cards, root.querySelector("[data-transition-played]")?.dataset.transitionPlayed];
        }
      JS
      expect(result).to eq(%w[loaded flip])
      altered = File.read(html).sub(/"integrity":"sha256-./) { |match| match[0...-1] + (match.end_with?("a") ? "b" : "a") }
      File.write(html, altered)
      page.go_to("about:blank")
      page.go_to("file://#{html}")
      expect(page.evaluate(<<~JS)).to be(true)
        async function() {
          const error = document.querySelector("#error");
          for (let i = 0; i < 100 && error.hidden; i++) await new Promise(r => setTimeout(r, 20));
          return !error.hidden && !window.__suadaShadowRoots?.length;
        }
      JS
    ensure
      browser.quit
    end
  end

  it "runs a plugin lint check against the rendered browser page" do
    skip "set SUADA_BROWSER_TEST=1" unless ENV["SUADA_BROWSER_TEST"] == "1"
    path = File.join(@dir, "deck.md")
    File.write(path, "---\nplugins: cards\n---\n# Cards")
    File.write(File.join(@dir, "suada.yml"), "lint:\n  cards-total: error\n")
    _, stderr, status = cli("lint", path, "--format", "json")
    expect(status.exitstatus).to eq(1)
    expect(stderr).to include("1 card pages")
  end
end
