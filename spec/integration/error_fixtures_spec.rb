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

  it "reports diagnostics for a file on another Windows drive" do
    skip "requires Windows drive paths" unless Gem.win_platform?

    error = Suada::BuildError.new(kind: :asset, file: "C:/talk/deck.md", message: "Cannot read the asset", help: "Check the asset path")
    base_dir = "D:/workspace"
    json = JSON.parse(Suada::Diagnostics.report([error], format: "json", base_dir:))
    expect(json.fetch("diagnostics").first.dig("span", "file")).to eq("C:/talk/deck.md")

    sarif = JSON.parse(Suada::Diagnostics.report([error], format: "sarif", base_dir:))
    result = sarif.fetch("runs").first.fetch("results").first
    expect(result.fetch("locations").first.dig("physicalLocation", "artifactLocation")).to eq("uri" => "file:///C:/talk/deck.md")
  end
end
