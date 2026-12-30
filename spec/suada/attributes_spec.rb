# frozen_string_literal: true

require "suada/attributes"

RSpec.describe Suada::Attributes do
  def read(text)
    described_class.parse(text, allowed: { label: :string, count: 0..10, keep: :flag }, file: "deck.md", line: 7)
  end

  it "says which values an attribute takes" do
    allowed = { keep: :flag, id: :key, fit: %w[fill none], count: 0..10, label: :string }
    help = lambda do |text|
      described_class.parse(text, allowed:, file: "deck.md", line: 7)
    rescue Suada::BuildError => e
      e.help
    end
    expect(["id", "id=a, count=1", "id=a　count=1"].map(&help)).to eq(["write id=NAME", *["put an ordinary space and no comma between two attributes"] * 2])
    expect(%w[keep=true id=A_b fit=big count=11 label w=1].map(&help)).to eq(
      ["write keep without a value", "use lowercase ASCII letters, digits and hyphens, as in id=first-part", "use one of: fill, none",
       "use a whole number from 0 to 10", 'give it a value, as in label="value"', "use one of: keep, id, fit, count, label"]
    )
  end

  it "suggests quotes for a value with spaces" do
    help = lambda do |text|
      read(text)
    rescue Suada::BuildError => e
      e.help
    end
    expect(["label=決済 API", "label=Pay now or later count=1", "label=Pay cuont", 'label="Pay" api', "label=Pay keep count=1 API", "count=1 API"].map(&help)).to eq(
      ['put quotes around a value with spaces, as in label="決済 API"', 'put quotes around a value with spaces, as in label="Pay now or later"', %(did you mean 'count'? put quotes around a value with spaces, as in label="Pay cuont"), "use one of: label, count, keep", described_class::HELP, described_class::HELP]
    )
  end

  it "decodes only quoted escapes and preserves single-quoted backslashes" do
    expect(read(%q{label="A\"B\\C\D" count=03 keep})).to eq(label: "A\"B\\C\\D", count: 3, keep: true)
    expect(read(%q{label='a \+ b'})).to eq(label: "a \\+ b")
  end

  ["{}", "", "label=", "keep=true", "count=-1", "count=11", "count=1.2", "wrong", "label=x label=y",
   'label="x"keep', "count"].each do |source|
    it "rejects #{source.inspect} at its original line" do
      expect { read(source) }.to raise_error(Suada::BuildError) do |error|
        expect([error.file, error.line]).to eq(["deck.md", 7])
      end
    end
  end
end
