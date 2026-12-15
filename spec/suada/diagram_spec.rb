# frozen_string_literal: true

require "tmpdir"
require "suada"

RSpec.describe "diagram components" do
  def diagram(options, body = "")
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, "# Demo\n::: {use=#{options}}\n#{body}\n:::\n")
      slide = Suada.compile(path).slides.first
      Nokogiri::HTML5.fragment(slide.html).at_css("[data-component]")
    end
  end

  it "draws an unlabelled right arrow and outlined box by default" do
    arrow = diagram("arrow")
    expect(arrow["data-style"]).to eq("solid")
    expect(arrow.at_css('svg[role="img"]')["aria-label"]).to eq("Right arrow")
    expect(arrow.at_css("p")).to be_nil
    box = diagram("shape")
    expect(box["data-style"]).to eq("outline")
    expect(box.at_css('svg[role="img"]')["aria-label"]).to eq("Box")
  end

  it "draws arrows in either axis, preserving a separate accessible Markdown label and keys" do
    %w[left right up down both].each do |direction|
      arrow = diagram("arrow variant=#{direction} style=dashed k=flow", "[**Send**]{k=action}")
      expect(arrow["data-geometry"]).to eq(direction)
      expect(arrow["data-k"]).to eq("flow")
      expect(arrow.at_css('p [data-k="action"] strong').text).to eq("Send")
      expect(arrow.at_css("svg")["viewBox"]).to eq(%w[up down].include?(direction) ? "0 0 96 320" : "0 0 320 96")
      expect(arrow.css("polygon").count).to eq(direction == "both" ? 2 : 1)
    end
    expect(diagram("arrow style=bold")["data-style"]).to eq("bold")
  end

  it "draws the selected shape with an optional label" do
    %w[box circle diamond pill].each do |variant|
      shape = diagram("shape variant=#{variant} style=solid", "`A < B`")
      expect(shape.at_css("svg")["aria-label"]).to eq(variant.capitalize)
      expect(shape.at_css("p code").text).to eq("A < B")
    end
    expect(diagram("shape style=dashed")["data-style"]).to eq("dashed")
  end

  it "rejects unknown geometry, incompatible styles and extra blocks at the opening fence" do
    [
      ["arrow variant=diagonal"], ["arrow style=outline"], ["shape variant=right"], ["shape style=bold"],
      ["shape active=1"], ["arrow", "first\n\nsecond"], ["shape", "- invalid"]
    ].each do |options, body|
      expect { diagram(options, body) }.to raise_error(Suada::BuildError, /arrow|shape/) do |error|
        expect(error.line).to eq(2)
      end
    end
  end
end
