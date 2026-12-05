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
