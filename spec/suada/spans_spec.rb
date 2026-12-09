# frozen_string_literal: true

require "tmpdir"
require "nokogiri"
require "suada/parser"

RSpec.describe "Motion markup" do
  def parse(markdown)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, markdown)
      Suada::Deck::Parsed.parse(Suada::Source.read(path))
    end
  end

  it "renders marked inline content without changing heading text and keys" do
    slide = parse("# [*Look*]{k=look} [~~here~~]{in=rise delay=20}").slides.first
    expect(slide.key).to eq("look-here")
    html = Nokogiri::HTML5.fragment(slide.fragments.first.inline_html)
    expect(html.at_css('[data-k="look"] em').text).to eq("Look")
    expect(html.at_css('[data-in="rise"][data-delay="20"] del').text).to eq("here")
  end

  it "preserves literal and escaped brackets, links, and code spans" do
    slide = parse(%q{# [literal] [[a]{k=x} b]{k=y} [[link](https://example.com)]{k=z} \[lit\]{k=y} `[c]{k=t}`}).slides.first
    html = Nokogiri::HTML5.fragment(slide.fragments.first.inline_html)
    expect(html.at_css('[data-k="y"] [data-k="x"]').text).to eq("a")
    expect(html.at_css('[data-k="z"] a').text).to eq("link")
    expect(html.at_css("code").text).to eq("[c]{k=t}")
    expect(html.text).to include("[literal]", "[lit]{k=y}")
  end

  it "reports reserved characters in decoded Markdown text and link metadata" do
    ["A &#xF0003; B", '[link](/path "title &#xF0001;")', "[link](/path/&#983042;)",
     '![figure](/photo.png "title &#983043;")'].each do |input|
      expect { parse("# Title\n+++\n#{input}") }.to raise_error(Suada::BuildError, /reserved motion marker/) do |error|
        expect([error.kind, error.slide_key, error.step_number, error.line]).to eq([:parse, "title", 2, 3])
      end
    end
  end

  it "preserves numeric references and motion-like markup verbatim in code spans and image descriptions" do
    slide = parse("# [*Hi* `&#xF0003;`]{k=greeting}\n\n![[example]{k=photo}](photo.png)").slides.first
    fragment = Nokogiri::HTML5.fragment(slide.fragments.first.inline_html)
    expect(fragment.at_css('[data-k="greeting"] code').text).to eq("&#xF0003;")
    expect(slide.fragments.last.alt).to eq("[example]{k=photo}")
  end

  it "reads transitions from the deck, slide and step" do
    deck = parse("---\ntransition: fade\n---\n<!-- {\"transition\":\"cut\"} -->\n# One\n+++ {transition=morph}\n# Two")
    expect(deck.settings[:transition]).to eq("fade")
    expect(deck.slides.first.settings[:transition]).to eq("cut")
    expect(deck.slides.first.steps.last.attrs[:transition]).to eq("morph")
  end

  [
    ["[a *b]{k=x} c*", /opening bracket/], ["[x]{unknown=bad}", /unknown|unsupported/],
    ["[x]{k=unfinished", /closing brace/], ["[x](https://example.com){k=x}", /link or image/],
    ["![figure](photo.png){k=photo}", /unsupported attribute/], ["x\u{f0001}", /reserved/]
  ].each do |input, message|
    it "reports invalid markup #{input} on its source line" do
      expect { parse("# Title\n\n#{input}") }.to raise_error(Suada::BuildError, message) do |error|
        expect(error.line).to eq(3)
      end
    end
  end
end
