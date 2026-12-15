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

  it "prints a private map from original event numbers to generated steps on request" do
    require "suada/cli"
    File.write(@input, JSON.generate(@data))
    args = ["trace", @input, "--key", "parse", "-o", @output, "--range", "3-6", "--split", "2", "--map"]
    expect { expect(Suada::CLI.start(args)).to eq(0) }
      .to output(/"event": 5,\s+"id": "shift-two",\s+"target": "#parse-2\/1"/).to_stdout
    expect(File.read(@output)).not_to include("suada.trace-map")
  end

  it "checks tree parentage and preserves identity for duplicate labels" do
    frame = @data["frames"][0]
    frame.merge!("nodes" => { "root" => "+", "left" => "E", "right" => "E" },
                 "edges" => [%w[root left], %w[root right]], "focus" => ["right"])
    generate
    node = Nokogiri::HTML5.fragment(Suada.compile(@output).slides.first.steps.first.html)
    expect(node.css("[data-k=left],[data-k=right]").map(&:text)).to eq(%w[E E])
    expect(node.at_css("[data-k=right][data-mark=a]")).not_to be_nil
    frame["edges"] << %w[right root]
    expect { generate }.to raise_error(Suada::BuildError, /frame 1.*cycle/)
  end

  it "replays a terminal transcript as text without executing commands or retaining control sequences" do
    @data = { "version" => "suada.terminal/1", "title" => "Build",
              "commands" => [{ "id" => "test", "command" => "echo 'hi'", "output" => "\e[32mhi\e[0m\r\n~~~\n+++\n", "exit" => 0 }] }
    generate
    slide = Suada.compile(@output).slides.first
    expect(slide.steps.size).to eq(3)
    first, middle, last = slide.steps.map { |step| Nokogiri::HTML5.fragment(step.html).text }
    expect(first).not_to include("+++")
    expect(middle).to include("hi\n~~~\n+++")
    expect(last).to include("exit 0", "hi\n~~~\n+++")
    expect(last).not_to include("[32m")
  end

  it "keeps one CSV axis and unit and distinguishes zero, missing data and focused code" do
    @input = @input.sub(".json", ".csv")
    File.write(@input, <<~CSV)
      category,value,unit,trials,code,focus
      before,30,ms,10,slow,1
      after,0,ms,10,fast,1
      optional,,ms,10,none,1
    CSV
    Suada::Trace.write(@input, key: "bench", out: @output)
    steps = Suada.compile(@output).slides.first.steps
    expect(steps.size).to eq(3)
    steps.each do |step|
      doc = Nokogiri::HTML5.fragment(step.html)
      expect(doc.text).to include("0–30 ms")
      expect(doc.at_css("pre .suada-code-line")).not_to be_nil
    end
    expect(steps[1].html).to include(">0<")
    expect(steps[2].html).to include("N/A")
    File.write(@input, File.read(@input).sub("after,0,ms", "after,0,s"))
    expect { Suada::Trace.write(@input, key: "bench", out: @output) }.to raise_error(Suada::BuildError, /unit/)
  end

  it "accepts a standalone parser adapter and the hand-written example through the same converter" do
    require_relative "../../lib/suada/examples/adapter/lib/suada-sum-trace"
    expected = generate
    @data = SuadaSumTrace.parse("1+2")
    expect(generate).to eq(expected)
    @data = SuadaSumTrace.parse("17 + 17")
    generate
    expect(Suada.compile(@output).slides.first.steps.last.html).to include("E(17+17)")
    expect { SuadaSumTrace.parse("1 - 2") }.to raise_error(ArgumentError)
  end
end
