# frozen_string_literal: true

require "tmpdir"
require "suada/browser_output"

RSpec.describe "print and lint" do
  it "prints one page per slide and measures overflowing slots in the browser" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      pdf = File.join(dir, "talk.pdf")
      File.write(path, "# First\n\nBody\n\n+++\n\n# More\n\n---\n\n# Next\n")
      rendered = Suada.compile(path)
      Suada::BrowserOutput.pdf(rendered, path, pdf)
      data = File.binread(pdf)
      expect(data).to start_with("%PDF")
      expect(data.scan(%r{/Type\s*/Page\b}).size).to eq(2)
      Suada::BrowserOutput.pdf(rendered, path, pdf, steps: "all")
      expect(File.binread(pdf).scan(%r{/Type\s*/Page\b}).size).to eq(3)
      expect(Suada::BrowserOutput.lint(rendered, path)).to be_empty
      Dir.mkdir(File.join(dir, "css"))
      File.write(File.join(dir, "css", "overrides.css"), ".slot-title { position: absolute; left: 1400px; }")
      expect(Suada::BrowserOutput.lint(Suada.compile(path), path).join("\n")).to include("first", "step 2", "slot-title")
    end
  end
end
