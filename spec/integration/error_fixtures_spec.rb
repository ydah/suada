# frozen_string_literal: true

require "suada"

RSpec.describe "Build error diagnostics" do
  Dir[File.expand_path("../fixtures/errors/*", __dir__)].each do |dir|
    it "reports #{File.basename(dir)} with its original source context" do
      expect { Suada.compile(File.join(dir, "deck.md")) }.to raise_error(Suada::BuildError) do |error|
        expect(Suada::Diagnostics.format(error, base_dir: dir)).to eq(File.read(File.join(dir, "expected.txt")))
      end
    end
  end
end
