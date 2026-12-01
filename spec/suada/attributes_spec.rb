# frozen_string_literal: true

require "suada/attributes"

RSpec.describe Suada::Attributes do
  def read(text)
    described_class.parse(text, allowed: { label: :string, count: 0..10, keep: :flag }, file: "deck.md", line: 7)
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
