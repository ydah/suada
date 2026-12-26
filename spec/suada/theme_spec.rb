# frozen_string_literal: true

require "tmpdir"
require "fileutils"
require "suada/scaffold"

RSpec.describe Suada::Theme do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      @deck = File.join(dir, "deck.md")
      File.write(@deck, "# [Alpha]{k=word}\n\n---\n\n# Beta")
      example.run
    end
  end

  def write(path, text)
    file = File.join(@dir, path)
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, text)
    file
  end

  it "styles alerts only in decks that use them and reports the slide line inside one" do
    expect(Suada.compile(@deck).css).not_to include("markdown-alert")
    File.write(@deck, "# A\n\n> [!WARNING] Back <up>\n> Keep [this]{k=copy}.\n\n> [!OTHER]\n> plain\n")
    deck = Suada.compile(@deck)
    body = Nokogiri::HTML5.fragment(deck.slides.first.html).at_css(".slot-body")
    expect(body.at_css(".markdown-alert-warning > .markdown-alert-title").text).to eq("Back <up>")
    expect(body.at_css(".markdown-alert [data-k=copy]").text).to eq("this")
    expect(body.at_css("blockquote").text.strip).to eq("[!OTHER]\nplain")
    expect(deck.css).to include(":where(.markdown-alert)")
    File.write(@deck, "# A\n\n> [!TIP]\n> <b>raw</b>\n")
    expect { Suada.compile(@deck) }.to raise_error(Suada::BuildError) { |error| expect([error.code, error.line]).to eq(["SU0210", 4]) }
  end

  it "recognises a deck that is mostly in Japanese unless it names a language" do
    language = ->(text) { File.write(@deck, text) && Suada.compile(@deck).settings.fetch(:lang) }
    japanese = "# 計画\n\n`bundle exec suada build deck.md` を実行します。\n\n```ruby\nputs one, two, three, four, five, six, seven, eight\n```\n"
    expect(language.call(japanese)).to eq("ja")
    expect(language.call("---\ntheme: light\n---\n#{japanese}")).to eq("ja")
    expect(language.call("---\nlang: en\n---\n#{japanese}")).to eq("en")
    expect(language.call("# Greetings\n\nPeople in Japan say こんにちは when they meet a friend in the street during the day.\n")).to eq("en")
    expect(language.call("# Plan\n\nOne\n\n<!-- ここで会場の皆さんに質問をして、答えを待ちます。 -->\n")).to eq("en")
    expect(language.call("# 计划\n\n这是一个中文演示文稿。\n")).to eq("en")
  end

  it "gives alerts Japanese titles in a Japanese deck" do
    File.write(@deck, "---\nlang: ja\n---\n# A\n\n> [!WARNING]\n> 本文\n\n- 一覧\n  > [!NOTE]\n  > 本文\n\n> [!TIP] Shortcut\n> 本文\n")
    body = Nokogiri::HTML5.fragment(Suada.compile(@deck).slides.first.html)
    expect(body.css(".markdown-alert-title").map(&:text)).to eq(%w[警告 補足 Shortcut])
  end

  it "styles task lists only in decks that use them" do
    expect(Suada.compile(@deck).css).not_to include("checkbox")
    File.write(@deck, "# A\n\n- [x] Done\n- [ ] Open\n")
    expect(Suada.compile(@deck).css).to include(':where(li > input[type="checkbox"])')
  end

  it "renders highlights, and emphasis that touches Japanese punctuation" do
    File.write(@deck, "# ==見出し==の話\n\nこれは**「重要」**です。**注意。**次へ ==[要点]{k=point}==を a == b == c と `==x==`\n")
    slide = Nokogiri::HTML5.fragment(Suada.compile(@deck).slides.first.html)
    expect(slide.css("mark").map(&:text)).to eq(%w[見出し 要点])
    expect(slide.css("strong").map(&:text)).to eq(%w[「重要」 注意。])
    expect(slide.at_css("mark [data-k=point]").text).to eq("要点")
    expect(slide.at_css(".slot-body").text).to include("a == b == c と ==x==")
  end

  it "keeps nested selectors scoped through layers, containers and selector lists" do
    css = <<~CSS
      @layer demo {
        [data-slide-key=beta] {
          @container (width > 400px) {
            &:where(.unknown, [data-k=word]) { content: ".slot-typo"; }
          }
        }
      }
    CSS
    file = write("css/test.css", css)
    expect { Suada.compile(@deck) }.to raise_error(Suada::BuildError) { |e|
      expect([e.kind, e.file, e.line, e.message]).to match([:theme, file, 4, /unknown element key 'word'/])
    }
    write("css/test.css", css.sub("beta", "alpha"))
    expect(Suada.compile(@deck).css).to eq(css.sub("beta", "alpha"))
  end

  it "checks escaped identifiers and keeps each :is alternative's slide scope" do
    css = ':is([data-slide-key=alpha] [data-k=word], [data-slide-key=beta] .slot-title) {}'
    write("css/test.css", css)
    expect(Suada.compile(@deck).css).to eq(css)
    write("css/test.css", css.sub(".slot-title") { '[data-k=\\77 ord]' })
    expect { Suada.compile(@deck) }.to raise_error(Suada::BuildError, /unknown element key 'word'/)
  end

  it "ignores balanced blocks and selector-like values in custom property declarations" do
    css = '.example { --tokens: { one } .slot-missing { two }; .slot-title {} }'
    write("css/test.css", css)
    expect(Suada.compile(@deck).css).to eq(css)
  end

  it "scopes paired functional selectors regardless of their order" do
    write("css/test.css", ":is([data-k=word]):where([data-slide-key=beta]) {}")
    expect { Suada.compile(@deck) }.to raise_error(Suada::BuildError, /unknown element key 'word'/)
  end

  it "selects installed theme files, gives local names precedence and emits packaged fonts" do
    theme = File.join(@dir, "installed")
    allow(Gem::Specification).to receive(:stubs_for).with("suada-theme-paper")
      .and_return([Struct.new(:full_gem_path).new(theme)])
    write("installed/layouts/page.html", '<section><slot name="title" accepts="inline" arity="1"></slot></section>')
    write("installed/css/10-font.css", '@font-face { font-family: Demo; src: url("../fonts/demo.woff2"); }')
    write("installed/css/20-color.css", ".gem {}")
    write("css/20-color.css", ".local {}")
    write("installed/fonts/demo.woff2", "theme font")
    font = write("fonts/demo.woff2", "local font")
    File.write(@deck, "---\ntheme: paper\n---\n# Talk")
    rendered = Suada.compile(@deck)
    expect(rendered.slides.first.layout).to eq("page")
    expect(rendered.css).to include(".local {}")
    expect(rendered.css).not_to include(".gem {}")
    asset = rendered.assets.key(font)
    expect(asset).to match(%r{\Aassets/[0-9a-f]{16}-demo\.woff2\z})
    expect(rendered.css).to include(%(url("#{asset}")))
    expect(rendered.inputs).to include(font, File.join(theme, "layouts"), File.join(@dir, "fonts"))
    Suada::Emitter::Distribution.write(rendered, out: File.join(@dir, "dist"))
    expect(File.binread(File.join(@dir, "dist", asset))).to eq("local font")
  end

  it "reports a missing packaged font at its stylesheet line" do
    file = write("css/theme.css", "@font-face {\n src: url(../fonts/missing.woff2);\n}")
    expect { Suada.compile(@deck) }.to raise_error(Suada::BuildError) { |e|
      expect([e.file, e.line, e.message]).to match([file, 2, /missing.woff2/])
    }
  end

  it "scaffolds each official theme as an editable deck" do
    %w[light dark talk].each do |name|
      project = File.join(@dir, name)
      Suada::Scaffold.create(project, theme: name)
      result = Suada.compile(File.join(project, "deck.md"))
      expect(result.settings[:theme]).to eq(name)
      expect(result.css).to include("--suada-font-size")
    end
  end
end
