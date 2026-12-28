# frozen_string_literal: true

require "tmpdir"
require "suada/parser"

RSpec.describe "Motion annotations" do
  def step(text)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, text)
      Suada::Deck::Parsed.parse(Suada::Source.read(path)).slides.fetch(0).steps.first
    end
  end

  it "preserves raw fence attributes alongside the lexer" do
    code = step("~~~text {glyphs k=expr mark-a='\\+' wipe=a flow}\n\\+\n~~~").fragments.first
    expect(code.lang).to eq("text")
    expect(code.attrs).to eq(glyphs: true, k: "expr", "mark-a": "\\+", wipe: "a", flow: true)
    expect(step("~~~ {k=line}\nx\n~~~").fragments.first.attrs).to eq(k: "line")
  end

  it "marks inline ranges, keeping their text and source line" do
    heading = step("# [small]{mark=a wipe}").fragments.first
    expect(heading.text).to eq("small")
    expect(heading.inline_html).to include('data-mark="a"', 'data-mark-in="wipe"', 'data-suada-line="1"')
  end

  it "identifies semantic motion errors on their source step" do
    ["# Title\n\n[word]{wipe}", "# Title\n+++\n~~~text {flow}\none\n~~~"].each_with_index do |input, index|
      expect { step(input) }.to raise_error(Suada::BuildError) do |error|
        expect([error.kind, error.slide_key, error.step_number, error.line]).to eq([:motion, "title", index + 1, 3])
      end
    end
  end

  it "parses one paragraph of inline Markdown as a separate callout" do
    result = step("# Demo\n\n::: {call='expr answer' tone=b below}\nExplain *this*.\n:::\n")
    expect(result.fragments.map(&:kind)).to eq([:heading])
    call = result.callouts.first
    expect([call.line, call.targets, call.tone, call.below]).to eq([3, %w[expr answer], "b", true])
    expect(call.inline_html).to eq("Explain <em>this</em>.")
    expect(step("# Demo\n\n::: {call=expr}\nExplain.\n:::\n").callouts.first.below).to be(false)
  end

  [
    ["~~~text {mark-a=foo}", /glyphs/], ["~~~text {from=old}", /glyphs/],
    ["~~~text {flow}", /glyphs/], ["~~~text {glyphs wipe=b mark-a=x}", /wipe/],
    ["[word]{wipe}", /wipe/], ["::: {call='x ?'}\nBody\n:::", /call/],
    ["::: {call=x}\n# Title\n:::", /paragraph/],
    ["::: {call=x}\nOne\n\nTwo\n:::", /paragraph/],
    ["::: {slot=left}\n::: {call=x}\nBody\n:::\n:::", /nested/]
  ].each do |source, message|
    it "rejects invalid annotations in #{source.lines.first.chomp.inspect}" do
      expect { step(source) }.to raise_error(Suada::BuildError, message)
    end
  end
end
