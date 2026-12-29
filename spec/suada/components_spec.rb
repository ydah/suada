# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require "suada"

RSpec.describe "typed components" do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = File.realpath(dir)
      @deck = File.join(@dir, "deck.md")
      @card = File.join(@dir, "components/card.html")
      FileUtils.mkdir_p(File.dirname(@card))
      File.write(@card, <<~HTML)
        <template data-component="card">
          <article class="card">
            <h3><slot name="title" accepts="inline" arity="1"></slot></h3>
            <slot name="body" accepts="blocks" arity="0..*"></slot>
          </article>
        </template>
      HTML
      example.run
    end
  end

  def compile(markdown)
    File.write(@deck, markdown)
    Suada.compile(@deck)
  end

  it "maps and checks nested components, preserving motion keys on cards and their contents" do
    deck = compile(<<~MARKDOWN)
      # Deck
      ::: {slot=body}
      ::: {use=card k=outer}
      ## Outer
      ::: {use=card}
      ## Middle
      ::: {use=card k=inner}
      ## Inner
      [content]{k=word}
      :::
      :::
      :::
      :::
    MARKDOWN
    root = Nokogiri::HTML5.fragment(deck.slides.first.html)
    expect(root.css("article h3").map(&:text)).to eq(%w[Outer Middle Inner])
    expect(root.at_css('[data-k="outer"] [data-k="inner"] [data-k="word"]').text).to eq("content")
    expect(deck.inputs).to include(@card)
    expect(deck.keys.fetch("deck")).to include("inner", "outer", "word")
  end

  it "accepts a component-only body and reports errors inside it at the Markdown source line" do
    FileUtils.mkdir_p(File.join(@dir, "layouts"))
    File.write(File.join(@dir, "layouts/cards.html"), '<section><slot name="body" accepts="component" arity="1"></slot></section>')
    expect(compile("::: {use=card}\n# Good\n:::\n").slides.first.html).to include("Good")
    expect { compile("::: {use=card}\ntext\n:::\n") }.to raise_error(Suada::BuildError) { |e|
      expect([e.kind, e.line, e.file]).to eq([:arity, 1, @deck])
    }
  end

  it "rejects a fourth nested component and preserves existing fence restrictions" do
    expect { compile(("::: {use=card}\n" * 4) + (":::\n" * 4)) }.to raise_error(Suada::BuildError) { |e|
      expect([e.kind, e.line, e.message]).to match([:parse, 4, /3/])
    }
    expect { compile("::: {use=card}\n::: {slot=body}\n:::\n:::\n") }.to raise_error(Suada::BuildError, /nested/)
  end

  it "refreshes checked contracts and HTML when a component changes in a preview session" do
    File.write(@deck, "# Page\n::: {use=card}\n## One\n:::\n")
    session = Suada::Pipeline::Session.new(@deck, preview: true)
    expect(session.compile.slides.first.html).to include("One")
    File.write(@card, File.read(@card).sub('class="card"', 'class="new"'))
    expect(session.compile.slides.first.html).to include('class="new"')
    File.write(@card, File.read(@card).sub('arity="1"', 'arity="2"'))
    expect { session.compile }.to raise_error(Suada::BuildError, /allows 2/)
  end

  it "checks slide-scoped CSS and exports assets referenced inside a component" do
    File.write(@card, <<~HTML)
      <template data-component="card"><figure>
        <slot name="thumbnail" accepts="image" arity="1"></slot>
      </figure></template>
    HTML
    FileUtils.mkdir_p(File.join(@dir, "css"))
    File.write(File.join(@dir, "css/site.css"), '[data-slide-key="page"] .slot-thumbnail {width: 20px}')
    File.binwrite(File.join(@dir, "thumb.png"), "thumbnail")
    deck = compile("# Page\n::: {use=card}\n![Icon](thumb.png)\n:::\n")
    src = Nokogiri::HTML5.fragment(deck.slides.first.html).at_css(".slot-thumbnail img")["src"]
    expect(deck.assets.fetch(src)).to eq(File.join(@dir, "thumb.png"))
  end

  it "keeps component titles out of the slide title and preserves cards on carry" do
    FileUtils.mkdir_p(File.join(@dir, "layouts"))
    File.write(File.join(@dir, "layouts/body-first.html"), <<~HTML)
      <section><slot name="body" accepts="component list" arity="1"></slot>
      <slot name="title" accepts="inline" arity="1"></slot></section>
    HTML
    deck = compile("# Page\n::: {use=card}\n## Component\n:::\n+++ {carry}\n# Next\n")
    expect(deck.slides.first.title).to eq("Page")
    expect(deck.slides.first.steps.map { |step| Nokogiri::HTML5.fragment(step.html).at_css(".card h3").text })
      .to eq(%w[Component Component])
  end

  it "requires a matching passive template and confines symlink resolution to components" do
    markdown = "# Page\n::: {use=card}\n## One\n:::\n"
    Dir.mktmpdir do |outside|
      target = File.join(outside, "outside.html")
      File.rename(@card, target)
      File.symlink(target, @card)
      expect { compile(markdown) }.to raise_error(Suada::BuildError, /inside/)
      File.unlink(@card)
      File.write(@card, '<template data-component="other"><aside></aside></template>')
      expect { compile(markdown) }.to raise_error(Suada::BuildError, /template/)
      File.write(@card, %(<template data-component="card"></template>\n) * 2)
      expect { compile(markdown) }.to raise_error(Suada::BuildError, /expected a template for component 'card'/)
      ['<img src=x onerror="alert(1)">', "<script>alert(1)</script>", '<p onclick="alert(1)">x</p>'].each do |unsafe|
        File.write(@card, %(<template data-component="card">\n#{unsafe}</template>))
        expect { compile(markdown) }.to raise_error(Suada::BuildError, /unsupported element or attribute/) { |error| expect([error.file, error.line]).to eq([@card, 2]) }
      end
    end
  end

  it "prefers local templates and reloads newly added overrides" do
    File.write(@deck, "# Page\n::: {use=hero}\n## Welcome\n:::\n")
    session = Suada::Pipeline::Session.new(@deck, preview: true)
    original = session.compile
    expect(original.css).to include(".suada-hero")
    expect(original.inputs).to include(File.join(@dir, "components"))
    override = File.join(@dir, "components/hero.html")
    File.write(override, File.read(@card).sub('component="card"', 'component="hero"'))
    local = session.compile
    expect(local.slides.first.html).to include('class="card"')
    expect(local.css).not_to include(".suada-hero")
    File.unlink(override)
    expect(session.compile.slides.first.html).to include("suada-hero")
  end

  it "keeps nested template content, keys and source origins inside built-ins" do
    deck = compile("# Page\n::: {use=compare k=pair}\n## A\n::: {use=card}\n### First\n:::\n## B\nSecond\n:::\n")
    root = Nokogiri::HTML5.fragment(deck.slides.first.html)
    expect(root.at_css('[data-k="pair"] article h3').text).to eq("First")
    expect(deck.origins.map { |row| row.dig("declaredAt", "line") }).to include(4, 5)
    expect(deck.inputs).to include(@card)
  end

  it "reserves geometry options for built-in arrows and shapes" do
    File.write(File.join(@dir, "components/arrow.html"), File.read(@card).sub('component="card"', 'component="arrow"'))
    expect(compile("# Demo\n::: {use=arrow}\n## Custom\n:::\n").slides.first.html).to include('class="card"')
    %w[arrow hero array stopwatch].each do |name|
      %w[variant=right style=solid].each do |attribute|
        expect { compile("# Page\n::: {use=#{name} #{attribute}}\n## Title\n:::\n") }
          .to raise_error(Suada::BuildError, /#{attribute.split("=").first}/) { |error| expect(error.line).to eq(2) }
      end
    end
  end

  it "rejects active on a template" do
    expect { compile("# Page\n::: {use=card active=1}\n## Title\n:::\n") }.to raise_error(Suada::BuildError, /active/)
  end
end
