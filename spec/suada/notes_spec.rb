# frozen_string_literal: true

require "suada"
require "tmpdir"

RSpec.describe "speaker notes" do
  def with_deck(markdown)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, markdown)
      yield path, dir
    end
  end

  it "keeps implicit legacy notes as text and explains how to enable step notes" do
    with_deck("# Title\n<!-- First **note** -->\n+++\n# Next\n<!-- Second note -->") do |path|
      data = JSON.parse(Suada::Manifest.notes_json(Suada.compile(path)))

      expect(data).to include("version" => 1, "notes" => { "title" => "First **note**\n\nSecond note" })
      expect(data.fetch("warning")).to include("notes: step", "notes: legacy")
    end
  end

  it "keeps the version 1 notes payload for explicit legacy mode" do
    with_deck("---\nnotes: legacy\n---\n# Title\n<!-- First -->\n+++\n# Next\n<!-- Second -->") do |path|
      data = JSON.parse(Suada::Manifest.notes_json(Suada.compile(path)))

      expect(data).to eq("version" => 1, "notes" => { "title" => "First\n\nSecond" })
    end
  end

  it "renders safe Markdown by slide and step without adding notes to a distribution" do
    with_deck(<<~MARKDOWN) do |path, dir|
      ---
      notes: step
      ---
      # Title
      <!-- Keep this **private**. -->
      +++
      # Another step
      <!--
      - Explain the [demo](https://example.com) and the [handout](handout.html).
      - Omit an [unsupported link](data:text/plain,example).
      - Omit ![an image](https://example.com/private.png) and <b>raw tags</b>.
      -->
      +++
      # No notes here
    MARKDOWN
      data = JSON.parse(Suada::Manifest.notes_json(Suada.compile(path)))
      expect(data.fetch("version")).to eq(2)
      note = data.fetch("notes").fetch("title")
      expect(note.fetch("slide")).to include("Keep this <strong>private</strong>.")
      step = Nokogiri::HTML5.fragment(note.fetch("steps").fetch("2"))
      expect(step.css("ul > li").size).to eq(3)
      expect(step.css("a[href]").map { |link| link["href"] }).to eq(%w[https://example.com handout.html])
      expect(step.css("img, b")).to be_empty
      expect(step.text).to include("an image", "raw tags", "unsupported link")
      expect(note.fetch("steps").keys).to eq(["2"])

      out = File.join(dir, "dist")
      Suada.build(path, out: out)
      expect(Dir.children(out)).not_to include("notes.json")
      expect(File.read(File.join(out, "slides", "000-title.html"))).not_to include("Keep this", "Explain the")
    end
  end

  it "reports an invalid notes mode on its setting line" do
    with_deck("---\nnotes: unknown\n---\n# Title") do |path|
      expect { Suada.compile(path) }.to raise_error(Suada::BuildError) do |error|
        expect(error.line).to eq(2)
      end
    end
  end
end
