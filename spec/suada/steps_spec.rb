# frozen_string_literal: true

require "tmpdir"
require "suada/parser"

RSpec.describe "Markdown steps" do
  def parse(text)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, text)
      Suada::Deck::Parsed.parse(Suada::Source.read(path))
    end
  end

  it "splits complete states and collects the notes into the slide" do
    slide = parse("# Title\n<!-- first -->\n+++ {auto=350 layout='new layout'}\n# Changed\n<!-- second -->").slides.first
    expect(slide.steps.map(&:number)).to eq([1, 2])
    expect(slide.steps.last.attrs).to eq(auto: 350, layout: "new layout")
    expect(slide.steps.last.fragments.first.line).to eq(4)
    expect(slide.notes).to eq("first\n\nsecond")
    expect(slide.key).to eq("title")
  end

  it "preserves fenced and commented separators" do
    slide = parse("# Example\n\n```\n+++\n```\n\n<!--\n+++\n-->").slides.first
    expect(slide.steps.length).to eq(1)
    expect(slide.steps.first.fragments.last.source).to eq("+++\n")
  end

  it "carries untouched slots, replaces body, and explicitly clears a slot" do
    slide = parse("# Hello\n\nFirst\n\n::: {slot=aside}\nOld\n:::\n+++ {carry}\nSecond\n\n::: {slot=aside}\n:::").slides.first
    parts = slide.steps.last.fragments
    expect(parts).to include(slide.steps.first.fragments.first)
    expect(parts.map(&:html).compact.join).to include("Second")
    expect(parts.map(&:html).compact.join).not_to include("First")
    expect(parts.last.children).to be_empty
  end

  it "keeps inherited body headings in their original slot" do
    slide = parse("# Title\n\n## Body\n+++ {carry}\n### Next title").slides.first
    step = slide.steps.last
    title = Suada::Fragment.title(step.fragments)
    expect(title.text).to eq("Next title")
    body = step.carried.find { |part| part.kind == :slot_group && part.slot == "body" }
    expect(body.children.first.text).to eq("Body")
    expect(body.line).to eq(3)
  end

  [
    ["# Hi\n+++\n<!-- {} -->\n# Bad", 3, /page settings/],
    ["# Hi\n+++\n+++", 2, /empty step/],
    ["# Hi\n+++suffix", 2, /step separator/],
    ["# Hi\n+++ {auto=60001}\n# Next", 2, /auto/],
    ["# Hi\n+++ {auto=0 auto=2}\n# Next", 2, /duplicate/],
    ["# Hi\n+++ {fx=confetti}\n# Next", 2, /fx/]
  ].each do |input, line, message|
    it "rejects #{input.lines[1].strip.inspect} with line and help" do
      expect { parse(input) }.to raise_error(Suada::BuildError, message) do |error|
        expect(error.line).to eq(line)
        expect(error.help).not_to be_empty
      end
    end
  end

  it "limits steps per slide" do
    expect { parse(Array.new(201, "# Hi\n").join("+++\n")) }.to raise_error(Suada::BuildError, /200/)
  end
end
