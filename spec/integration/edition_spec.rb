# frozen_string_literal: true

require "suada/cli"

RSpec.describe "Edition compilation" do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      @path = File.join(dir, "deck.md")
      @config = File.join(dir, "suada.yml")
      @out = File.join(dir, "dist")
      File.write(File.join(dir, "private.png"), "image")
      File.write(@path, <<~MD)
        <!-- {"key":"a"} -->
        # A
        <!-- 秘密 -->
        +++
        # Second

        ---

        <!-- {"key":"b","skip":true} -->
        # Private
        ![Private](private.png)

        ---

        <!-- {"key":"d","draft":true} -->
        # Draft

        ---

        <!-- {"key":"c"} -->
        # C
        +++
        # 日本語
        <!-- 手元だけ -->
        +++
        # Last
      MD
      File.write(@config, <<~YAML)
        editions:
          web:
            purpose: public
            include: [a, c]
            keyframes: {c: [2, 3]}
          stage:
            purpose: stage
            include: [a, b, c]
            routes:
              main:
                slides: [a, c]
                budget: {a: 3m, c: 2m}
      YAML
      example.run
    end
  end

  it "preserves the 1.0 defaults" do
    deck = Suada.compile(@path)
    expect(deck.slides.map(&:key)).to eq(%w[a b c])
    expect(deck.slides.reject { |s| s.settings[:skip] }.sum { |s| s.steps.size }).to eq(5)
    expect(Suada::BrowserOutput.selected_steps(deck, "last").size).to eq(3)
    expect(Suada::BrowserOutput.selected_steps(deck, "all").size).to eq(6)
    expect(deck.assets.size).to eq(1)
    expect(deck.slides.first.notes).to eq("秘密")
    expect(Suada::Emitter::Static.outline(deck)).not_to include("秘密")
  end

  it "names the editions when one is unknown" do
    expect { Suada.compile(@path, edition: "wbe") }.to raise_error(Suada::BuildError, "unknown edition 'wbe'") { |error| expect(error.help).to match(/\Ause one of: .*\bweb\b/) }
  end

  it "selects before rendering in all APIs and never includes speaker data in a public deck" do
    deck = Suada.compile(@path, edition: "web")
    expect(deck.slides.map(&:key)).to eq(%w[a c])
    expect(deck.slides.map(&:notes)).to eq(["", ""])
    expect(Suada.model(@path, edition: "web").slides.map(&:key)).to eq(%w[a c])
    expect(Suada.diagnostics(@path, edition: "web")).to be_empty
    expect(deck.assets).to be_empty
    expect(Suada::BrowserOutput.selected_steps(deck, "last").size).to eq(2)
    expect(Suada::BrowserOutput.selected_steps(deck, "all").size).to eq(5)
    expect(Suada::BrowserOutput.selected_steps(deck, "keyframes").map { |_, step| step.number }).to eq([2, 2, 3])
    expect(Suada.compile(@path, edition: "stage").routes.dig("main", "budget", "a")).to eq("3m")
    expect(Suada.build(@path, out: @out, edition: "web", reader: true).slide_count).to eq(2)
    expect(JSON.parse(File.read("#{@out}/manifest.json"))["slides"].map { |s| s["hasNotes"] }).to eq([false, false])
    expect(File.read("#{@out}/read.html")).to include("#c/2", "日本語")
    expect(Dir.glob("#{@out}/slides/*").size).to eq(2)
    expect(Dir.glob("#{@out}/assets/*")).to be_empty
    expect(Suada::CLI.start(%W[build #{@path} --edition web --reader --single-file #{@dir}/one.html])).to eq(0)
    html = File.read("#{@dir}/one.html")
    expect(html).to include("日本語", "type=\"search\"")
    %w[秘密 手元だけ private.png Draft].each { |word| expect(html).not_to include(word) }
    expect { expect(Suada::CLI.start(%W[export pdf #{@path} --edition web --notes -o x.pdf])).to eq(2) }.to output(/notes/).to_stderr
  end

  it "rejects broken selections at the configuration line including unsaved edits" do
    session = Suada::Pipeline::Session.new(@path, edition: "web")
    %w[unknown d a,a c,a].push("").each do |keys|
      yaml = File.read(@config).sub("a, c", keys)
      expect { session.compile(unsaved: { @config => yaml }) }.to raise_error(Suada::BuildErrors) { |e|
        expect([e.code, e.file, e.line]).to eq(["SU0240", @config, 4])
      }
    end
    File.write(@config, "editions:\n  web: {}\n  web: {}")
    expect(Suada.diagnostics(@path, edition: "web").first.line).to eq(3)
  end

  it "combines complete chapters, resolves named destinations and catches stale references" do
    chapter = File.join(@dir, "end.md")
    File.write(chapter, "<!-- {\"key\":\"end\",\"first_step\":\"start\"} -->\n# End\n+++ {name=answer}\n# Answer")
    File.write(@config, "chapters: [end.md]\n")
    File.write(@path, "# A\n\n[Go](#end/@answer)")
    deck = Suada.compile(@path)
    expect(deck.step_names).to eq("end" => { "start" => 1, "answer" => 2 })
    expect(deck.inputs).to include(chapter)
    File.write(chapter, File.read(chapter).sub("name=answer", "name=other"))
    expect(Suada.diagnostics(@path).first.code).to eq("SU0221")
    File.write(chapter, File.read(chapter).sub("name=other", "name=start"))
    expect(Suada.diagnostics(@path).first.file).to eq(chapter)
  end

  it "reports links to missing slides whatever characters they use" do
    links = %w[#Two #計画 #next%20steps #%E8%A8 # #two/ #two]
    File.write(@path, "# One\n\n#{links.map { |link| "[x](#{link})" }.join(' ')}\n\n---\n\n# Two\n\n---\n\n# 計画\n\n---\n\n# Next steps\n")
    errors = Suada::CompilationContext.enum_for(:broken_links, Suada.compile(@path)).to_a
    expect(errors.map { |error| [error.message, error.severity, error.help[/\Adid you mean '\S+'|\Alinks use the slide key/]] }).to eq(
      [["unknown destination #Two", "warning", "did you mean 'two'"], ["unknown destination #計画", "warning", "links use the slide key"],
       ["unknown destination #next steps", "warning", "did you mean 'next-steps'"], ["unknown destination #\uFFFD", "warning", nil]]
    )
  end

  it "keeps the chapter path of a slide whose repeated key gets a number" do
    chapter = File.join(@dir, "end.md")
    File.write(chapter, "# A\n")
    File.write(@config, "chapters: [end.md]\n")
    File.write(@path, "# A\n")
    expect(Suada.compile(@path).files).to eq("a-2" => chapter)
  end

  it "checks the exact generated inventory and inputs before delegating publish" do
    deck = Suada.compile(@path, edition: "web")
    Suada::Emitter::Distribution.write(deck, out: @out, cover: false, record: true)
    publish = -> { Suada::Publisher.run(Suada.compile(@path, edition: "web"), @out, [RbConfig.ruby, "-e", "exit 7"]) }
    expect(publish.call).to eq(7)
    File.write("#{@out}/extra", "old")
    expect { publish.call }.to raise_error(Suada::BuildError, /extra/)
    File.unlink("#{@out}/extra")
    File.write(@path, File.read(@path).sub("秘密", "new"))
    changed = Suada.compile(@path, edition: "web")
    expect(changed.display_digest).to eq(deck.display_digest)
    expect(changed.input_digest).not_to eq(deck.input_digest)
    expect { publish.call }.to raise_error(Suada::BuildError, /input/)
  end
end

RSpec.describe "Edition boundaries" do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      @path = File.join(dir, "deck.md")
      @config = File.join(dir, "suada.yml")
      File.write(@path, <<~MARKDOWN)
        <!-- {"key":"a","section":"internal","time":"2m"} -->
        # [Secret]{k=origin}

        ---

        <!-- {"key":"b"} -->
        # Opening

        ---

        <!-- {"key":"c","section":"Finish","time":"1m"} -->
        # Conclusion
      MARKDOWN
      File.write(@config, <<~YAML)
        editions:
          web:
            purpose: public
            include: [b, c]
          stage:
            purpose: stage
            include: [b, c]
      YAML
      example.run
    end
  end

  it "drops private section labels, resets the cover, cuts gaps and rejects lost motion origins" do
    stage = Suada.compile(@path, edition: "stage")
    expect(stage.settings[:sections].first).to include("name" => "internal", "start" => 0, "end" => 0)
    deck = Suada.compile(@path, edition: "web")
    expect(Suada::Manifest.for(deck, version: 3)).to include(title: "Opening", slideCount: 2)
    expect(deck.settings[:sections]).to eq([{ "name" => "Finish", "plannedMs" => 60_000, "start" => 1, "end" => 1 }])
    File.write(@path, File.read(@path).sub('"key":"b"', '"key":"b","transition":"morph"').sub("# Opening", "# [Next]{k=next from=origin}"))
    expect(Suada.compile(@path).slides.size).to eq(3)
    expect { Suada.compile(@path, edition: "web") }.to raise_error(Suada::BuildError, /origin/)
  end

  it "never reintroduces drafts through replacement files" do
    File.write(@config, File.read(@config).sub("purpose: public", "purpose: public\n    replace: {b: answer.md}"))
    File.write("#{@dir}/answer.md", "<!-- {\"key\":\"b\",\"draft\":true} -->\n# Hidden")
    expect { Suada.compile(@path, edition: "web") }.to raise_error(Suada::BuildError, /replacement/)
    File.write("#{@dir}/answer.md", "<!-- {\"key\":\"b\"} -->\n# Explained\n<!-- memo -->")
    expect(Suada.compile(@path, edition: "web").slides.first).to have_attributes(title: "Explained", notes: "")
  end

  it "recognises the language from the chapters, also while one is edited" do
    File.write(@config, "chapters: [chapter.md]")
    chapter = File.join(@dir, "chapter.md")
    File.write(chapter, "# 計画\n\nここに日本語の本文を書きます。\n")
    session = Suada::Pipeline::Session.new(@path)
    expect(session.compile.settings.fetch(:lang)).to eq("ja")
    expect(session.compile(unsaved: { chapter => "# Plan\n" }).settings.fetch(:lang)).to eq("en")
    File.write(@path, "---\nlang: en\n---\n# A\n")
    expect(session.compile.settings.fetch(:lang)).to eq("en")
  end

  it "reports missing layouts at the declaring chapter and honors unsaved text" do
    chapter = File.join(@dir, "chapter.md")
    File.write(@config, "chapters: [chapter.md]")
    File.write(chapter, "<!-- {\"key\":\"last\",\"layout\":\"gone\"} -->\n# Last")
    errors = Suada.diagnostics(@path)
    expect(errors.first.file).to eq(chapter)
    expect(errors.first.diagnostic.span.column).to be_positive
    session = Suada::Pipeline::Session.new(@path)
    expect(session.compile(unsaved: {chapter => "# Done"}).slides.last.title).to eq("Done")
  end

  it "rejects changed files, wrong editions, and paths containing the local receipt" do
    deck = Suada.compile(@path, edition: "web")
    expect { Suada::Emitter::Distribution.write(deck, out: @dir, record: true, cover: false) }.to raise_error(Suada::BuildError)
    dir = File.join(@dir, "site")
    Suada::Emitter::Distribution.write(deck, out: dir, record: true, cover: false)
    command = [RbConfig.ruby, "-e", "exit 77"]
    expect { Suada::Publisher.run(Suada.compile(@path, edition: "stage"), dir, command) }.to raise_error(Suada::UsageError)
    File.write("#{dir}/outline.html", "X")
    expect { Suada::Publisher.run(deck, dir, command) }.to raise_error(Suada::BuildError, /outline/)
  end
end

RSpec.describe "Public references" do
  it "rebuilds section metadata from replacement slides and checks bare slide links" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, "<!-- {\"key\":\"a\",\"section\":\"secret\",\"time\":\"9m\"} -->\n# Intro\n\n---\n\n<!-- {\"key\":\"b\"} -->\n# B")
      File.write("#{dir}/public.md", "<!-- {\"key\":\"a\",\"section\":\"Public\",\"time\":\"2m\"} -->\n# Hello\n\n[Next](#b)")
      config = "editions:\n  web:\n    purpose: public\n    include: [a, b]\n    replace: {a: public.md}"
      File.write("#{dir}/suada.yml", config)
      deck = Suada.compile(path, edition: "web")
      expect(deck.settings[:sections].first).to include("name" => "Public", "plannedMs" => 120_000)
      expect(deck.settings[:time]).to eq(120_000)
      File.write("#{dir}/suada.yml", config.sub("[a, b]", "[a]"))
      expect { Suada.compile(path, edition: "web") }.to raise_error(Suada::BuildError, /#b/)
    end
  end

  it "reads each picture with its description and skips steps that the next one repeats" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      %w[one two].each { |name| File.write(File.join(dir, "#{name}.svg"), %(<svg xmlns="http://www.w3.org/2000/svg" width="20" height="10"><title>#{name}</title></svg>)) }
      File.write(path, "<!-- {\"key\":\"grow\"} -->\n# Grow\n\n- A\n\n+++ {carry}\n\n- A\n- B\n\n---\n\n<!-- {\"key\":\"swap\"} -->\n# Swap\n\n![Chart](one.svg)\n\n+++ {carry}\n\n![Chart](two.svg)\n")
      deck = Suada.compile(path)
      Suada::Emitter::Distribution.write(deck, out: "#{dir}/out", reader: true, cover: false)
      html = Nokogiri::HTML5(File.read("#{dir}/out/read.html"))
      expect(html.css("a[data-step]").map { |link| [link.parent.name, link["href"], link.text] }).to eq(
        [["h2", "index.html#grow/2", "Grow"], ["h3", "index.html#swap/1", "Step 1"], ["h3", "index.html#swap/2", "Step 2"]]
      )
      expect(html.css("article img + small").map(&:text)).to eq(%w[Chart Chart])
      expect(html.css("article img").map { |image| File.file?(File.join(dir, "out", image["src"])) }).to eq([true, true])

      next unless ENV["SUADA_BROWSER_TEST"] == "1"

      require_relative "../support/chrome"
      Suada::Emitter::Static.single_file(deck, "#{dir}/one.html", reader: true)
      browser = Chrome.start
      page = browser.create_page
      page.go_to("file://#{dir}/one.html")
      page.evaluate("document.querySelector('#reader').showPopover()")
      expect(page.evaluate("Promise.all([...document.querySelectorAll('#reader img')].map(async i => { await i.decode(); return i.naturalWidth; }))")).to eq([20, 20])
    ensure
      browser&.quit
    end
  end

  it "keeps reader footnotes local, aligns tables, returns focus and searches at 320px" do
    skip "set SUADA_BROWSER_TEST=1" unless ENV["SUADA_BROWSER_TEST"] == "1"
    require_relative "../support/chrome"
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, "<!-- {\"key\":\"a\"} -->\n# Hello\n\n日本語[^1] [step](#a/@two)\n\n[^1]: 詳細\n\n+++ {carry name=two}\n\n`parse.y++`\n\n| A | B |\n| --- | ---: |\n| Longer than its heading | 1 |")
      Suada::Emitter::Static.single_file(Suada.compile(path), "#{dir}/talk.html", reader: true)
      browser = Chrome.start(window_size: [320, 640])
      page = browser.create_page
      page.command("Emulation.setDeviceMetricsOverride", width: 320, height: 640, deviceScaleFactor: 1, mobile: true)
      page.go_to("file://#{dir}/talk.html")
      page.evaluate("document.querySelector('#reader').showPopover()")
      expect(page.evaluate("document.documentElement.scrollWidth <= 320")).to be(true)
      expect(page.evaluate("new Set([...document.querySelectorAll('[id]')].map(n=>n.id)).size === document.querySelectorAll('[id]').length")).to be(true)
      edges = "[...document.querySelectorAll('#reader tr')].map(row => [...row.children].map(cell => cell.getBoundingClientRect().right).join())"
      expect(page.evaluate(edges).uniq.size).to eq(1)
      page.evaluate("document.querySelector('#reader [data-footnote-ref]').click()")
      expect(page.evaluate("document.activeElement.textContent")).to include("詳細")
      page.evaluate("document.querySelector('#reader [data-footnote-backref]').click()")
      expect(page.evaluate("document.activeElement.hasAttribute('data-footnote-ref')")).to be(true)
      page.evaluate("const q=document.querySelector('#reader input');q.value='parse.y++';q.dispatchEvent(new Event('input'))")
      expect(page.evaluate("document.querySelectorAll('#reader article:not([hidden])').length")).to eq(1)
    ensure
      browser&.quit
    end
  end
end
