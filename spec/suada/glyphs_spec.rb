# frozen_string_literal: true

require "tmpdir"
require "suada"

RSpec.describe "glyph motion" do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      File.write(File.join(dir, "pipeline.html"), <<~HTML)
        <section>
          <slot name="input" accepts="code" arity="1"></slot>
          <slot name="output" accepts="code" arity="0..1"></slot>
        </section>
      HTML
      example.run
    end
  end

  def block(slot, attrs, text, lang = "text")
    "::: {slot=#{slot}}\n```#{lang} {#{attrs}}\n#{text}\n```\n:::\n"
  end

  def compile(body)
    deck = File.join(@dir, "deck.md")
    File.write(deck, "---\nlayouts: pipeline.html\n---\n" + body)
    Suada.compile(deck)
  end

  def sections(body)
    Nokogiri::HTML5.fragment(compile(body).slides.first.html).css("section")
  end

  it "preserves syntax tokens and original Unicode positions, including newlines" do
    root = sections(block("input", "glyphs k=src mark-a='2:2-3' wipe=a", "puts\n日本語", "ruby")).first
    chars = root.css(".suada-g")
    expect(chars.map(&:text).join).to eq("puts日本語")
    expect(chars.map { |g| g["data-i"].to_i }).to eq([0, 1, 2, 3, 5, 6, 7])
    expect(root.css("[data-mark=a]").map(&:text)).to eq(%w[本 語])
    expect(root.css("[data-mark-in=wipe]").size).to eq(2)
    expect(root.at_css(".highlight span[class] .suada-g")).not_to be_nil
  end

  it "distinguishes inheritance, explicit derivation and replacement flow" do
    source = block("input", "glyphs k=expr", "3 + 4 * 2")
    step2 = source + block("output", "glyphs k=partial from=expr flow", "3 + 8")
    step3 = block("input", "glyphs k=partial", "3 + 8") + block("output", "glyphs k=answer from=partial flow", "11")
    a, b, c = sections([source, step2, step3].join("\n+++\n\n"))
    expr = a.css(".slot-input .suada-g").map { |g| g["data-k"] }
    result = b.css(".slot-output .suada-g")
    expect(result.map { |g| g["data-from"] }).to eq(expr.take(5))
    expect(c.css(".slot-input .suada-g").map { |g| g["data-k"] }).to eq(result.map { |g| g["data-k"] })
  end

  it "uses the explicit origin when another block has the same text and slot" do
    first = block("input", "glyphs k=want", "ABC") + block("output", "glyphs k=other", "XYZ")
    second = block("output", "glyphs k=new from=want flow", "XYZ")
    old, current = sections(first + "\n+++ {carry}\n" + second)
    source_keys = old.css(".slot-input .suada-g").map { |node| node["data-k"] }
    previous_keys = old.css(".slot-output .suada-g").map { |node| node["data-k"] }
    result = current.css(".slot-output .suada-g")
    expect(result.map { |node| node["data-from"] }).to eq(source_keys)
    expect(result.map { |node| node["data-k"] } & previous_keys).to be_empty
  end

  it "keeps an existing block's named identity and derives only its new characters" do
    first = block("input", "glyphs k=want", "ABC") + block("output", "glyphs k=result", "XY")
    second = block("output", "glyphs k=result from=want", "XC")
    old, current = sections(first + "\n+++ {carry}\n" + second)
    x, c = current.css(".slot-output .suada-g").to_a
    expect(x["data-k"]).to eq(old.at_css(".slot-output .suada-g")["data-k"])
    expect(c["data-from"]).to eq(old.css(".slot-input .suada-g").last["data-k"])
  end

  it "keeps matching characters through insertion, reuses unnamed plate keys and derives replacements" do
    first, second = sections(block("input", "glyphs", "abc") + "\n+++\n" + block("input", "glyphs flow", "axcy"))
    old = first.css(".suada-g").map { |g| g["data-k"] }
    current = second.css(".suada-g")
    expect(current.map { |g| g["data-k"] }.values_at(0, 2)).to eq(old.values_at(0, 2))
    expect(current[1]["data-from"]).to eq(old[1])
    expect(second.at_css("pre")["data-plate-key"]).to eq(first.at_css("pre")["data-plate-key"])
  end

  it "reports ambiguous literal markers, invalid coordinates, and both glyph limits" do
    expect { compile(block("input", "glyphs mark-a=日", "日本日")) }.to raise_error(Suada::BuildError, /1:1, 1:3/)
    expect { compile(block("input", "glyphs mark-a=0:2", "日本")) }.to raise_error(Suada::BuildError, /out of range/)
    expect { compile(block("input", "glyphs", "a" * 2001)) }.to raise_error(Suada::BuildError, /2000/)
    File.write(File.join(@dir, "pipeline.html"), '<section><slot name="input" accepts="code" arity="1..*"></slot></section>')
    expect { compile(block("input", "glyphs", "a" * 1900) * 3) }.to raise_error(Suada::BuildError, /5000/)
  end

  it "places callouts outside slots and validates targets, tones, and glyph sources" do
    callout = "\n::: {call=expr tone=a below}\nExplain **this**.\n:::\n"
    body = block("input", "glyphs k=expr", "a") + callout
    root = sections(body).first
    call = root.at_css(".suada-call[data-on=expr][data-below]")
    expect(call.parent).to eq(root)
    expect(call.at_css("strong").text).to eq("this")
    Dir.mkdir(File.join(@dir, "css"))
    File.write(File.join(@dir, "css", "theme.css"), "[data-tone=b] {}")
    expect { compile(body) }.to raise_error(Suada::BuildError, /unknown tone/)
    File.write(File.join(@dir, "css", "theme.css"), "[data-tone=a] {}")
    expect { compile(body) }.not_to raise_error
    expect { compile(block("input", "k=other", "a") + callout) }.to raise_error(Suada::BuildError, /call target/)
    expect { compile(block("input", "k=expr", "a") + "\n+++\n" + block("input", "glyphs from=expr", "b")) }
      .to raise_error(Suada::BuildError, /glyph/)
  end
end
