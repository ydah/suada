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

  it "keeps the hierarchy, inline keys and one-based selection in a static tree" do
    page = frames("::: {use=tree active=4}\n#{tree}\n:::").first
    expect(page.at_css('.suada-tree [data-k="lhs"]').text).to eq("left")
    expect(page.at_css('li li li [aria-current="step"]').text).to eq("a")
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
    key = pages.first.at_css(".suada-stack-input li")["data-k"]
    expect(key).not_to be_nil
    expect(pages[1].at_css(".suada-stack-values li:last-child")["data-k"]).to eq(key)
    expect(pages.first.at_css(".suada-stack a")).to be_nil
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
