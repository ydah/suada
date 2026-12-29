# frozen_string_literal: true

require "tmpdir"
require "suada"

RSpec.describe "data structures" do
  def frames(body)
    Dir.mktmpdir do |dir|
      file = File.join(dir, "deck.md")
      File.write(file, "# Demo\n#{body}\n")
      Suada.compile(file).slides.fetch(0).steps.map { |step| Nokogiri::HTML5.fragment(step.html) }
    end
  end

  let(:tree) { "- Add\n  - [left]{k=lhs}\n  - Mul\n    - a\n    - b" }

  it "numbers array cells from zero while selecting items from one in both linear structures" do
    %w[array linked-list].each do |name|
      pages = frames("::: {use=#{name} active=2}\n- A\n- [**B**]{k=second}\n- C\n:::")
      expect(pages.size).to eq(1)
      root = pages.first.at_css(".suada-#{name}")
      expect(root.at_css('li[aria-current="step"] [data-k="second"] strong').text).to eq("B")
      expect(root.css(".suada-index").map(&:text)).to eq(name == "array" ? %w[0 1 2] : [])
    end
  end

  it "rejects nested lists and missing positions in linear structures" do
    %w[array linked-list].each do |name|
      expect { frames("::: {use=#{name}}\n- a\n  - b\n:::") }.to raise_error(Suada::BuildError, /list/)
      expect { frames("::: {use=#{name} active=2}\n- a\n:::") }.to raise_error(Suada::BuildError, /active/)
    end
  end

  it "selects a map entry by body row and preserves inline Markdown" do
    page = frames("::: {use=map active=2}\n| Key | Value |\n| --- | --- |\n| A | 1 |\n| B | **2** |\n:::").first
    expect(page.at_css('.suada-map tbody tr[aria-current="step"] strong').text).to eq("2")
  end

  it "requires a two-column map with at least one nonempty, unique key" do
    ["", "| | 1 |", "| A | 1 |\n| **A** | 2 |"].each do |rows|
      expect { frames("::: {use=map active=1}\n| Key | Value |\n| --- | --- |\n#{rows}\n:::") }.to raise_error(Suada::BuildError, /map/)
    end
    expect { frames("::: {use=map active=1}\n| K | A | B |\n| --- | --- | --- |\n| i | 1 | 2 |\n:::") }.to raise_error(Suada::BuildError, /map/)
  end

  it "keeps the hierarchy, inline keys and one-based selection in a static tree" do
    page = frames("::: {use=tree active=4}\n#{tree}\n:::").first
    expect(page.at_css('.suada-tree [data-k="lhs"]').text).to eq("left")
    expect(page.at_css('li li li [aria-current="step"]').text).to eq("a")
  end

  it "grows a tree to the right in a text size that fits" do
    list = ->(markdown, attrs = "") { frames("::: {use=tree variant=right#{attrs}}\n#{markdown}\n:::").first.at_css(".suada-tree > ul") }
    expect(list.call(tree, " active=4")["data-grow"]).to eq("right")
    size = ->(markdown) { list.call(markdown)["style"].scan(/[\d.]+/).map(&:to_f) }
    expect(size.call("- あいう\n")).to eq([4.2, 1.8])
    expect(size.call("- あいう\n  - か\n  - あ<br>い\n")).to eq([7.3, 4.9])
    expect(size.call("- あいう\n  - #{"か" * 30}\n")).to eq([18.3, 4.4])
    expect(frames("::: {use=traversal variant=right}\n#{tree}\n:::").size).to eq(10)
    expect { list.call(tree, " style=bold") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to eq("remove style from 'tree'") }
    expect { frames("::: {use=tree variant=up}\n#{tree}\n:::") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to include("variant=right") }
  end

  it "gives long labels more room and leaves the size of short ones to the styles" do
    style = ->(name, body, attrs = "") { frames("::: {use=#{name}#{attrs}}\n#{body}\n:::").first.at_css(".suada-#{name} > ul, .suada-#{name} > table")["style"] }
    map = ->(cell) { "| Key | Value |\n| --- | --- |\n| A | #{cell} |" }
    expect([style.call("array", "- 12\n- 18"), style.call("map", map.call("€3")), style.call("tree", tree)]).to eq([nil, nil, nil])
    expect(style.call("array", "- 月\n- 月曜日", " active=2")).to eq("--suada-room: 3.6em")
    expect(style.call("array", "- #{'月' * 20}")).to eq("--suada-room: 5.2em")
    expect(style.call("map", map.call("残り十二本"))).to eq("--suada-room: 17.8em")
    # The word stays whole, and the other label takes two lines.
    expect(style.call("tree", "- A\n  - Authentication\n  - 東日本にある支店")).to eq("--suada-tree-width: 16.3")
  end

  it "shares no class with a layout, whose slides its styles would change" do
    layouts = Dir[File.expand_path("../../lib/suada/defaults/named_layouts/*.html", __dir__)].flat_map { |path| File.read(path).scan(/suada-[\w-]+/) }
    %w[center columns stack].each do |name|
      page, css = %w[defaults/named_layouts/%s.html styles/%s.css].map { |path| File.read(File.expand_path("../../lib/suada/#{format(path, name)}", __dir__)) }
      expect(css.scan(/^:where\(\.(suada-[\w-]+)/).flatten).to include(page[/suada-slide .*?(suada-[\w-]+)"/, 1])
    end
    expect(layouts & Suada::Components::STYLES.values.flatten.map { |name| "suada-#{name}" }).to be_empty
  end

  it "visits each node on entry and exit in depth-first order on real slide steps" do
    pages = frames("::: {use=traversal}\n#{tree}\n:::")
    expect(pages.map { |page| page.at_css("section")["data-step"].to_i }).to eq((1..10).to_a)
    expect(pages.map { |page| page.at_css('[aria-current="step"]').text.strip })
      .to eq(%w[Add left left Mul a a b b Mul Add])
    expect(pages.map { |page| page.at_css(".suada-action").text.strip })
      .to eq(%w[enter enter leave enter enter leave enter leave leave leave])
  end

  it "moves the remaining input onto the stack, reduces values and pops the last entry" do
    pages = frames("::: {use=stack}\n~~~\npush <a>\npush +\npush b\nreduce 3 a + b\npop\n~~~\n:::")
    expect(pages.map { |page| page.css(".suada-stack-values li").map(&:text) })
      .to eq([["<a>"], ["<a>", "+"], ["<a>", "+", "b"], ["a + b"], []])
    expect(pages.first.css(".suada-stack-input li").map(&:text)).to eq(%w[+ b])
    expect(pages[1].at_css('.suada-stack [aria-current="step"]').text).to eq("+")
    key = pages.first.at_css(".suada-stack-input li")["data-k"]
    expect(key).not_to be_nil
    expect(pages[1].at_css(".suada-stack-values li:last-child")["data-k"]).to eq(key)
    expect(pages.first.at_css(".suada-stack a")).to be_nil
  end

  it "dequeues the oldest value and preserves the remaining input's motion key" do
    pages = frames("::: {use=queue}\n~~~\nenqueue <a>\nenqueue b\ndequeue\ndequeue\n~~~\n:::")
    expect(pages.map { |page| page.css(".suada-queue-values li").map(&:text) }).to eq([["<a>"], ["<a>", "b"], ["b"], []])
    expect(pages.map { |page| page.at_css('.suada-queue [aria-current="step"]')&.text }).to eq(["<a>", "<a>", "b", nil])
    expect(pages.first.at_css(".suada-queue a")).to be_nil
    key = pages.first.at_css(".suada-queue-input li")["data-k"]
    expect(key).not_to be_nil
    expect(pages[2].at_css(".suada-queue-values li")["data-k"]).to eq(key)
  end

  it "selects a queue snapshot and reports invalid operations on the source line" do
    pages = frames("::: {use=queue active=2}\n~~~\nenqueue a\ndequeue\n~~~\n:::")
    expect(pages.size).to eq(1)
    expect(pages.first.at_css(".suada-action").text).to eq("dequeue")
    expect { frames("::: {use=queue}\n~~~\ndequeue\n~~~\n:::") }
      .to raise_error(Suada::BuildError, /underflow/) { |error| expect(error.line).to eq(4) }
    expect { frames("::: {use=queue}\n~~~\npush x\n~~~\n:::") }.to raise_error(Suada::BuildError, /operation/)
  end

  it "allows a single frame to be selected alongside explicit steps" do
    pages = frames("::: {use=traversal active=4}\n#{tree}\n:::\n+++ {carry}\n# Next")
    expect(pages.map { |page| page.at_css('[aria-current="step"]').text.strip }).to eq(%w[Mul Mul])
  end

  it "derives linkable step names when the slide has a first step name" do
    Dir.mktmpdir do |dir|
      file = File.join(dir, "deck.md")
      File.write(file, <<~MARKDOWN)
        <!-- {"key":"demo","first_step":"walk"} -->
        # Demo
        ::: {use=traversal}
        - a
        :::
      MARKDOWN
      expect(Suada.compile(file).step_names["demo"]).to eq("walk" => 1, "walk-2" => 2)
    end
  end

  it "stops generating steps when a local template appears in preview" do
    Dir.mktmpdir do |dir|
      file = File.join(dir, "deck.md")
      File.write(file, "# Demo\n::: {use=traversal}\n#{tree}\n:::\n")
      session = Suada::Pipeline::Session.new(file, preview: true)
      expect(session.compile.slides.first.steps.size).to eq(10)
      Dir.mkdir(File.join(dir, "components"))
      File.write(File.join(dir, "components/traversal.html"), <<~HTML)
        <template data-component="traversal"><slot name="body" accepts="list" arity="1"></slot></template>
      HTML
      expect(session.compile.slides.first.steps.size).to eq(1)
    end
  end

  it "rejects malformed structure data and invalid operations at the source" do
    expect { frames("::: {use=tree}\n- a\n- b\n:::") }.to raise_error(Suada::BuildError, /root/)
    expect { frames("::: {use=tree active=7}\n#{tree}\n:::") }.to raise_error(Suada::BuildError, /active/)
    expect { frames("::: {use=stack}\n~~~\npush x\nreduce 2 y\n~~~\n:::") }
      .to raise_error(Suada::BuildError, /underflow/) { |error| expect(error.line).to eq(5) }
    expect { frames("::: {use=stack}\n~~~\nadd 2\n~~~\n:::") }.to raise_error(Suada::BuildError, /operation/)
  end

  it "rejects ambiguous expansion or more than 200 steps" do
    expect { frames("::: {use=traversal}\n#{tree}\n:::\n+++\n# Next") }.to raise_error(Suada::BuildError, /ambiguous/)
    expect { frames("::: {use=stack}\n~~~\n#{"push x\n" * 201}~~~\n:::") }.to raise_error(Suada::BuildError, /200/)
  end
end
