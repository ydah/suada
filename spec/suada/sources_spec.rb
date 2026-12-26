# frozen_string_literal: true

require "tmpdir"
require "suada"

RSpec.describe "source excerpts" do
  around do |example|
    Dir.mktmpdir do |dir|
      @path = File.join(dir, "deck.md")
      @src = File.join(dir, "sample.rb")
      @session = Suada::Pipeline::Session.new(@path)
      File.write(@src, ("private\n" * 11) + "  +++\n  👩‍💻\nsecret\n")
      example.run
    end
  end

  def deck(options, body = "")
    File.write(@path, <<~MD)
      <!-- {"key":"rule"} -->
      # Rule

      ```ruby {src="sample.rb" #{options}}
      #{body}```

      +++ {carry}

      Next

      ---

      # Independent
    MD
  end

  it "maps the same declaration through carry and uses excerpt-relative graphemes and rows" do
    deck("range=12-13 k=body glyphs lines focus=2 mark-a=2:1 dedent")
    result = @session.compile
    expect(result.inputs).to include(@src)
    expect(result.assets).to be_empty
    result.slides.first.steps.each do |step|
      node = Nokogiri::HTML5.fragment(step.html)
      expect(node.at_css("pre").text).to eq("+++\n👩‍💻\n")
      expect(node.at_css('[data-line-number="2"]:not([data-dim]) [data-mark=a]').text).to eq("👩‍💻")
      expect(step.html).not_to match(/private|secret|sample.rb/)
    end
    origins = result.origins.select { |item| item["source"] }
    expect(origins.map { |item| item.dig("position", "step") }).to eq([1, 2])
    expect(origins.last).to include("declaredAt" => { "file" => "deck.md", "line" => 4 },
                                    "source" => { "file" => "sample.rb", "lines" => [12, 13] },
                                    "removedPrefixes" => ["  ", "  "])
  end

  it "re-resolves unsaved, moved, missing and restored snippets without invalidating an unrelated slide" do
    deck("range=12")
    first = @session.compile
    text = ("x\n" * 11) + "unsaved\n"
    changed = @session.compile(unsaved: { @src => text })
    expect(changed.slides.first.html).to include("unsaved")
    expect(changed.slides.last).to equal(first.slides.last)
    File.unlink(@src)
    expect { @session.compile }.to raise_error(Suada::BuildErrors, /sample.rb/)
    File.write(@src, text)
    File.write(@path, "\n" + File.read(@path))
    updated = @session.compile
    expect(updated).to eq(Suada.compile(@path))
    expect(updated.origins.find { |row| row["source"] }.dig("declaredAt", "line")).to eq(5)
  end

  it "rejects implicit full text, nonempty bodies, bad ranges, invalid UTF-8 and symlinks outside the root" do
    ["", "range=3-2", "range=0", "range=all region=x", "range=15"].each do |options|
      deck(options)
      error = Suada.diagnostics(@path).fetch(0)
      expect([error.code, error.line, error.slide_key]).to eq(["SU0220", 4, "rule"])
    end
    expect(JSON.parse(Suada::Diagnostics.json(Suada.diagnostics(@path))).dig("diagnostics", 0, "related", 0, "line")).to eq(14)
    deck("range=all", "conflict\n")
    expect { Suada.compile(@path) }.to raise_error(Suada::BuildError, /empty/)
    deck("range=all")
    File.binwrite(@src, "\xFF")
    expect { Suada.compile(@path) }.to raise_error(Suada::BuildError, /UTF-8/)
    File.unlink(@src)
    File.symlink(__FILE__, @src)
    expect { Suada.compile(@path) }.to raise_error(Suada::BuildError, /inside/)
  end

  it "rejects duplicate and crossed markers and relocates named regions" do
    deck("region=reduce dedent")
    source = "# suada:start reduce\n\tfoo\n\t bar\n# suada:end reduce\n"
    File.write(@src, source)
    first = @session.compile
    File.write(@src, "preamble\n" + source)
    updated = @session.compile
    expect(first.slides.first.html).to eq(updated.slides.first.html)
    expect(updated.origins.find { |row| row["source"] }.dig("source", "lines")).to eq([3, 4])
    [source * 2, source.sub("foo", "# suada:start inner"), source.lines.first, ""].each do |bad|
      File.write(@src, bad)
      expect { @session.compile }.to raise_error(Suada::BuildErrors, /region/)
    end
  end
  it "pins only on request and distinguishes changes outside an excerpt from a changed selection" do
    deck("range=12 k=code")
    require "suada/snippets"
    io = StringIO.new
    check = ->(update = false) { Suada::Snippets.check(@session.compile, update:, io:) }
    lock = File.join(File.dirname(@path), "suada-snippets.lock")
    expect(check.call).to be(false)
    expect(File).not_to exist(lock)
    expect(check.call(true)).to be(true)
    pinned = File.read(lock)
    expect(pinned).not_to match(/secret|private|\+\+\+/)
    File.write(@src, File.read(@src).sub("secret", "hidden"))
    expect(check.call).to be(true)
    expect(io.string).to include("outside")
    File.write(@src, File.read(@src).sub("+++", "changed"))
    expect(check.call).to be(false)
    expect(io.string).to include("rule/1/code/code", "-   +++", "+   changed")
    expect(File.read(lock)).to eq(pinned)
    expect(check.call(true)).to be(true)
    expect(check.call).to be(true)
  end

  it "aligns before and after excerpts without inserting copyable labels, line numbers, or gap text" do
    root = File.dirname(@path)
    Dir.mkdir(File.join(root, "layouts"))
    File.write(File.join(root, "layouts/compare.html"), <<~HTML)
      <section><slot name="title" accepts="inline" arity="1"></slot>
      <div><slot name="code" accepts="code" arity="2"></slot></div></section>
    HTML
    left = "a\nb\nkeep\nold 👩‍💻\nend\n"
    right = "b\na\nkeep\nnew 👩‍💻\nextra\nend\n"
    File.write(@src, left)
    File.write(File.join(root, "other.rb"), right)
    File.write(@path, <<~MD)
      # Compare

      ```text {src=sample.rb range=all lines compare=before cite=https://example.org/tree#L1}
      ```

      ```text {src=other.rb range=all lines compare=after}
      ```
    MD
    result = Suada.compile(@path)
    expect(result.css).to include("attr(data-sign)")
    node = Nokogiri::HTML5.fragment(result.slides.first.html)
    expect(node.css("pre").map(&:text)).to eq([left, right])
    expect(node.at_css("a")["href"]).to eq("https://example.org/tree#L1")
    expect(node.css("[data-diff=move]").length).to eq(2)
    expect(node.at_css("[data-diff=add]").text).to eq("extra")
    expect(node.css("[data-gap]").map(&:text)).to include("end")
    expect(node.css("[data-change]").map(&:text).join).to eq("oldnew")
    File.write(@path, File.read(@path).sub("https://example.org/tree#L1", "file:///private.txt"))
    expect { Suada.compile(@path) }.to raise_error(Suada::BuildError, /cite/)
  end

  it "keeps ordinary mapped origins available through the direct compiler stages" do
    File.write(@path, "# Test\n")
    parsed = Suada::Deck::Parsed.parse(Suada::Source.read(@path))
    layouts = Suada.compile(@path).layouts
    mapped = Suada::Deck::Mapped.map(parsed, layouts)
    checked = Suada::Deck::Checked.check(mapped)
    result = Suada::Deck::Rendered.render(checked)
    expect(result.origins.first.dig("declaredAt", "file")).to eq("deck.md")
  end

  it "names a missing file without Ruby internals" do
    File.write(@path, "# A\n\n```ruby {src=missing.rb range=1}\n```\n")
    expect { Suada.compile(@path) }.to raise_error(Suada::BuildError, "missing.rb: No such file or directory")
  end

  it "collects excerpt failures on different slides in the diagnostics pass" do
    File.write(@path, ["one", "two"].map { |id| "# #{id}\n\n```ruby {src=missing.rb range=1}\n```\n" }.join("\n---\n\n"))
    expect(Suada.diagnostics(@path).map(&:slide_number)).to eq([1, 2])
  end
end
