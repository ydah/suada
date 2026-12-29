# frozen_string_literal: true

require "tmpdir"
require "fileutils"
require "suada"
require "suada/watcher"

RSpec.describe "incremental compilation" do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      @path = File.join(dir, "deck.md")
      example.run
    end
  end

  def write(name, content)
    path = File.join(@dir, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
  end

  def compile(text)
    write("deck.md", text)
    @session ||= Suada::Pipeline::Session.new(@path)
    result = @session.compile
    expect(result).to eq(Suada.compile(@path))
    result
  end

  it "reuses independent slides and stops a morph chain at an equivalent final step" do
    text = ["# First\n\nBefore\n\n+++\n\n# End\n\n[shared]{k=anchor}",
            "<!-- {\"transition\":\"morph\"} -->\n# Second\n\n[derived]{from=anchor}",
            "# Third"].join("\n\n---\n\n")
    original = compile(text)
    updated = compile(text.sub("Before", "After"))
    expect(updated.slides[1]).to equal(original.slides[1])
    expect(updated.slides[2]).to equal(original.slides[2])

    write("deck.md", text.sub("k=anchor", "k=another"))
    expect { @session.compile }.to raise_error(Suada::BuildErrors, /anchor/)
    expect(compile(text)).to eq(original)
  end

  it "reuses the slides whose lists and code appear in steps" do
    text = "# One\n\nA\n\n---\n\n<!-- {\"reveal\":true} -->\n# List\n\n- a\n- b\n\n---\n\n# Code\n\n```ruby {focus=1|2}\n1\n2\n```\n"
    original = compile(text)
    expect(original.slides.map { |slide| slide.steps.size }).to eq([1, 2, 2])
    compile(text.sub("A\n", "B\n")).slides.drop(1).zip(original.slides.drop(1)).each { |slide, before| expect(slide).to equal(before) }
    moved = compile(text.sub("A\n", "A\n\nB\n"))
    expect(moved.slides.last.steps.map(&:html).zip(original.slides.last.steps.map(&:html))).to all(satisfy { |now, before| now.equal?(before) })
  end

  it "tracks line shifts, insertions, draft status, removal and global settings" do
    text = "# One\n\nA\n\n---\n\n# Two\n\n[example]{k=here}\n\n<!-- note -->\n"
    compile(text)
    compile(text.sub("A\n", "A\nB\nC\n"))
    compile("# Zero\n\n---\n\n" + text)
    compile(text.sub("# One", "<!-- {\"draft\":true} -->\n# One"))
    result = compile("---\nbreaks: true\n---\n" + text.sub("A\n", "A\nB\n"))
    expect(result.slides.first.html).to include("<br>")
  end

  it "updates the page total on every slide when one is added" do
    text = "---\npage_numbers: total\n---\n# One\n\n---\n\n# Two\n"
    numbers = [text, "#{text}\n---\n\n# Three\n"].map { |deck| compile(deck).slides.map { |slide| slide.html[%r{\d / \d}] } }
    expect(numbers).to eq([["1 / 2", "2 / 2"], ["1 / 3", "2 / 3", "3 / 3"]])
    text = text.sub("page_numbers: total", "progress: true")
    widths = [text, "#{text}\n---\n\n# Three\n"].map { |deck| compile(deck).slides.map { |slide| slide.html[/width:([\d.]+)%/, 1] } }
    expect(widths).to eq([%w[50.0 100.0], %w[33.33 66.67 100.0]])
  end

  it "moves the lines inside footnotes" do
    text = "# One\n\n---\n\n# Two\n\nx[^1]\n\n[^1]: see ![](missing.png)\n"
    session = Suada::Pipeline::Session.new(@path)
    lines = [text, text.sub("# One", "# One\n\nmore")].map do |deck|
      write("deck.md", deck)
      session.compile
    rescue Suada::BuildError => e
      e.line
    end
    expect(lines).to eq([9, 11])
  end

  it "numbers a slide that moved while an earlier slide took its title" do
    compile("# One\n\n---\n\n# Two\n")
    expect(compile("# Two\n\nMore\n\n---\n\n# Two\n").slides.map(&:key)).to eq(%w[two two-2])
  end

  it "revalidates layouts, CSS and referenced images after failed and successful edits" do
    text = "# Photo\n\n![sample](pic.png)\n\n---\n\n# Words\n"
    layout = '<section><slot name="title" accepts="inline" arity="1"></slot><slot name="image" accepts="image" arity="0..1"></slot></section>'
    write("layouts/own.html", layout)
    write("css/style.css", ".slot-title {}")
    write("pic.png", "first")
    original = compile(text)
    write("pic.png", "other")
    updated = compile(text)
    expect(updated.slides.first.html).not_to eq(original.slides.first.html)
    expect(updated.slides.last).to equal(original.slides.last)
    write("css/style.css", ".slot-absent {}")
    expect { @session.compile }.to raise_error(Suada::BuildErrors, /unknown slot/)
    write("css/style.css", "body { color: red }")
    expect(compile(text).slides.first).to equal(updated.slides.first)
    write("layouts/own.html", layout.sub("<section>", '<section class="updated">'))
    expect(compile(text).slides.last.html).to include("updated")
    File.unlink(File.join(@dir, "pic.png"))
    expect { @session.compile }.to raise_error(Suada::BuildErrors, /pic.png/)
  end

  it "resolves relative partials again when an identical layout symlink changes targets" do
    layout = '<section><slot name="title" accepts="inline" arity="1"></slot><suada-include src="part.html"></suada-include></section>'
    %w[first second].each do |name|
      write("layouts/#{name}/own.html", layout)
      write("layouts/#{name}/part.html", "<footer>#{name}</footer>")
    end
    link = File.join(@dir, "layouts/own.html")
    File.symlink("first/own.html", link)
    text = "# Same layout"
    expect(compile(text).slides.first.html).to include("<footer>first</footer>")
    before = Suada::Watcher.fingerprint([link])
    FileUtils.ln_sf("second/own.html", link)
    expect(Suada::Watcher.fingerprint([link])).not_to eq(before)
    expect(compile(text).slides.first.html).to include("<footer>second</footer>")
  end

  it "lists parse, contract and motion errors across slides in source order" do
    text = "No title\n\n---\n\n# Raw\n\n<span>bad</span>\n\n---\n\n# Motion\n\n[broken]{from=absent}"
    write("deck.md", text)
    errors = Suada.diagnostics(@path)
    expect(errors.map(&:slide_number)).to eq([1, 2, 3])
    expect(errors.map(&:kind)).to eq(%i[arity parse motion])
    expect(Suada::Diagnostics.json(errors)).to include("SU0210")
    write("deck.md", 56.times.map { |i| "# S#{i}\n\n<x>bad</x>" }.join("\n\n---\n\n"))
    expect(Suada.diagnostics(@path).map(&:slide_number)).to eq((1..50).to_a)
  end

  it "checks duplicate keys and section totals even when other slides have errors" do
    write("deck.md", "---\ntime: 1m\n---\n<!-- {\"section\":\"Intro\",\"time\":\"2m\",\"key\":\"same\"} -->\n# One\n\n---\n\n<!-- {\"key\":\"same\"} -->\n# Two\n\n---\n\n# Broken\n\n<span>x</span>")
    errors = Suada.diagnostics(@path)
    expect(errors.map(&:message).join("\n")).to include("duplicate slide key", "section total", "raw HTML")
  end

  it "adds source locations to preview content while preserving motion keys" do
    text = "# Hello\n\nA [link]{k=link}.\n\n+++ {carry}\n\n- item"
    write("deck.md", text)
    preview = Suada::Pipeline::Session.new(@path, preview: true).compile
    normal = Suada.compile(@path)
    roots = Nokogiri::HTML5.fragment(preview.slides.first.html).css("section")
    expect(roots.map { |root| root["data-suada-line"] }).to eq(%w[1 7])
    expect(roots.first.at_css(".slot-title")["data-suada-line"]).to eq("1")
    expect(roots.first.at_css("p")["data-suada-line"]).to eq("3")
    expect(roots.last.at_css("ul")["data-suada-line"]).to eq("7")
    expect(normal.slides.first.html).not_to include("data-suada-line")
    expect(roots.flat_map { |root| root.css("[data-k]").map { |n| n["data-k"] } }).to eq(
      Nokogiri::HTML5.fragment(normal.slides.first.html).css("[data-k]").map { |n| n["data-k"] }
    )
  end

  it "rebases cached notes, trace positions and preview tags without changing quoted prose" do
    text = <<~MARKDOWN
      # One

      ---

      <!-- {"key":"two"} -->
      # Two

      A [span]{k=here} and literal `data-suada-line="18"`.

      <!-- note -->

      +++ {carry}

      ::: {call=here}
      A callout.
      :::
    MARKDOWN
    write("deck.md", text)
    session = Suada::Pipeline::Session.new(@path, preview: true)
    session.compile
    write("deck.md", text.sub("# One", "# One\n\nExtra paragraph."))
    expect(session.compile).to eq(Suada::Pipeline::Session.new(@path, preview: true).compile)
  end

  it "rebases multiline preview tags with quoted angle brackets while preserving literal attributes and code" do
    html = <<~'HTML'
      <p title="😀 < x > 0" data-example=' data-suada-line="11"'
         data-suada-line="23">literal data-suada-line="42"</p>
      <p title='example <i data-suada-line="15">' data-suada-line="23">Text</p>
      <pre data-suada-line="32"><code>&lt;q data-suada-line="65"&gt;</code></pre>
    HTML
    shifted = html.gsub('line="23"', 'line="21"').sub('line="32"', 'line="30"')
    expect(Suada::Parser::SourceLines.html(html, -2)).to eq(shifted)
    expect(Suada::Parser::SourceLines.html(shifted, 2)).to eq(html)
  end

  it "recognizes a source attribute when the tag wraps immediately before it" do
    html = "<section title=\"1 > 0 and 0 < 1\"\ndata-suada-line=\"9\">Word</section>"
    expect(Suada::Parser::SourceLines.html(html, 1)).to eq(html.sub('line="9"', 'line="10"'))
  end

  it "propagates changed automatic and glyph keys as far as a later morph consumes them" do
    text = <<~MARKDOWN
      ---
      transition: morph
      ---
      # A

      First paragraph.

      ```ruby {glyphs}
      x = 1
      ```

      ---

      # B

      First paragraph.

      ```ruby {glyphs}
      x = 1
      ```

      ---

      <!-- {"transition":"cut"} -->
      # C
    MARKDOWN
    original = compile(text)
    updated = compile(text.sub("First paragraph.", "Different paragraph.").sub("x = 1", "y = 2"))
    expect(updated.slides[1].html).not_to eq(original.slides[1].html)
    expect(updated.slides[2]).to equal(original.slides[2])
  end

  it "reports independent errors after a failed morph predecessor without inventing missing origins" do
    text = "# Bad\n\n<x>broken</x>\n\n---\n\n<!-- {\"transition\":\"morph\"} -->\n# B\n\n[B]{from=missing}\n\n---\n\nNo title"
    write("deck.md", text)
    expect(Suada.diagnostics(@path).map(&:slide_number)).to eq([1, 3])
    text = text.sub("<x>broken</x>", "Readable")
    write("deck.md", text)
    expect(Suada.diagnostics(@path).map(&:slide_number)).to eq([2, 3])
  end

  it "reads an image again only after it changes" do
    write("a.png", "one")
    write("b.png", "two")
    original = compile("# A\n\n![A](a.png)\n\n---\n\n# B\n\n![B](b.png)")
    read = []
    allow(Digest::SHA256).to receive(:file).and_wrap_original do |digest, file|
      read << File.basename(file)
      digest.call(file)
    end
    write("b.png", "2nd")
    changed = @session.compile
    expect(read.grep(/png/).uniq).to eq(["b.png"])
    expect(changed.input_digest).not_to eq(original.input_digest)
    expect(changed).to eq(Suada.compile(@path))
  end

  %w[motion steps].each do |fixture|
    it "matches the #{fixture} golden slide files on cold and warm compilation" do
      dir = File.expand_path("../fixtures/decks/#{fixture}", __dir__)
      session = Suada::Pipeline::Session.new(File.join(dir, "deck.md"))
      2.times do
        deck = session.compile
        files = Dir.glob(File.join(dir, "expected/slides/*.html"))
        expect(deck.slides.map(&:html)).to eq(files.map { |file| File.read(file) })
        expect(Suada::Manifest.for(deck)).to eq(Suada::Manifest.for(Suada.compile(File.join(dir, "deck.md"))))
      end
    end
  end
end
