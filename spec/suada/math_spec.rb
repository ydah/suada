# frozen_string_literal: true

require "suada"

RSpec.describe "MathML" do
  it "renders both forms at build time and keeps the outer powers' terms when expanding a square" do
    slides = Suada.compile(File.expand_path("../fixtures/decks/math/deck.md", __dir__)).slides
    first, second = Nokogiri::HTML5.fragment(slides.first.html).css("section").to_a
    expect(first.at_css('math[display="inline"] msub').text).to eq("xi")
    expect(first.at_css("code").text).to eq("$x_i$")
    old = first.at_css('math[display="block"]')
    expanded = second.at_css('math[display="block"]')
    expect(old.css("msup > mrow > mi").map(&:text)).to eq(%w[a b])
    variables = old.css("mi").map { |node| node["data-k"] }
    expect(variables).to all(be_a(String))
    expect(expanded.css("msup > mi").map { |node| node["data-k"] }).to eq(variables)
    expect(expanded.css("mi").map { |node| node["data-k"] }.uniq.size).to eq(4)
    expect(expanded.at_css("msup > mn")["data-k"]).to eq(old.at_css("msup > mn")["data-k"])
  end

  def render(source)
    Suada::Parser::MathML.new(source, "deck.md", 3).render("inline")
  end

  it "builds nested fractions, roots, subscripts, superscripts and escaped operators" do
    formula = Nokogiri::HTML5.fragment(render('\frac{\sqrt{a_1^2}}{α}<b'))
    expect(formula.at_css("mfrac > mrow > msqrt msubsup").text).to eq("a12")
    expect(formula.css("mo").map(&:text)).to eq(["<"])
  end

  it "reports malformed scripts, unclosed groups and excessive nesting as build errors" do
    ["x^", "x^2^3", "{a", "(a+b", ("{" * 67) + "a" + ("}" * 67)].each do |source|
      expect { render(source) }.to raise_error(Suada::BuildError)
    end
  end
end
