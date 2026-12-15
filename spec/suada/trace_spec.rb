# frozen_string_literal: true

require "tmpdir"
require "suada"
require "suada/trace"

RSpec.describe "trace conversion" do
  around do |example|
    Dir.mktmpdir do |dir|
      @input = File.join(dir, "expr.json")
      @output = File.join(dir, "parse.md")
      @data = JSON.parse(File.read(File.expand_path("../../lib/suada/examples/expr.json", __dir__)))
      example.run
    end
  end

  def generate(**options)
    File.write(@input, JSON.generate(@data))
    Suada::Trace.write(@input, key: "parse", out: @output, **options)
  end

  it "generates repeatable Markdown with independently addressable parser states and stable keys" do
    text = generate
    expect(generate).to eq(text)
    expect(text).to eq(File.read(@output))
    deck = Suada.compile(@output)
    expect(deck.step_names.fetch("parse").fetch("shift-plus")).to eq(4)
    slide = deck.slides.fetch(0)
    expect(slide.notes).to be_empty
    expect(slide.steps.length).to eq(6)
    before, after = slide.steps[2..3].map { |step| Nokogiri::HTML5.fragment(step.html).css(".slot-body p") }
    expect(before[1].at_css("[data-k=op]").text).to eq("+")
    expect(after[0].at_css("[data-k=op]").text).to eq("+")
    expect(after[0].text).to include("E(1) +")
    expect(after[1].text).to include("2 $")
    expect(after[2].text).to include("+ を shift")
  end

  it "keeps literal command syntax, links, brackets and backticks inside text" do
    @data["tokens"]["n1"] = '[test]{k=bad} <x> ` ![image](private.jpg)'
    @data["title"] = "+++ [x]{k=bad} #"
    @data["frames"][0]["action"] = '](url) [x]{k=bad} <!-- note -->'
    generate
    slide = Suada.compile(@output).slides.first
    node = Nokogiri::HTML5.fragment(slide.steps.first.html)
    expect(node.at_css("[data-k=n1]").text).to eq(@data["tokens"]["n1"])
    expect(node.at_css("[data-k=bad],a,img")).to be_nil
    expect(node.text).to include(@data["frames"][0]["action"], @data["title"])
  end

  it "reports the exact event and leaves the previous output untouched on error or after manual edits" do
    original = generate
    @data["frames"][3]["stack"] << "op"
    expect { generate }.to raise_error(Suada::BuildError, /frame 4.*op/)
    expect(File.read(@output)).to eq(original)
    @data["frames"][3]["stack"].pop
    File.write(@output, original.sub("shift", "edited"))
    expect { generate }.to raise_error(Suada::BuildError, /edited/)
    expect(File.read(@output)).to include("edited")
  end

  it "splits long traces into complete slides and selects a one-based range" do
    @data["frames"] = 201.times.map { |i| @data["frames"][0].merge("id" => "id-#{i + 1}") }
    expect { generate }.to raise_error(Suada::BuildError, /frame 201/)
    generate(split: 200)
    deck = Suada.compile(@output)
    expect(deck.slides.map { |slide| slide.steps.length }).to eq([200, 1])
    expect(deck.step_names.dig("parse-2", "id-201")).to eq(1)
    expect(deck.slides.last.html).to include("data-k=\"op\"")
    generate(range: "200-201")
    expect(Suada.compile(@output).step_names.fetch("parse")).to eq("id-200" => 1, "id-201" => 2)
  end
end
