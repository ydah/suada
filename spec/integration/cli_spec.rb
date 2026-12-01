# frozen_string_literal: true

require "open3"
require "tmpdir"
require "json"

RSpec.describe "suada CLI" do
  around do |example|
    Dir.mktmpdir { |dir| @dir = dir; example.run }
  end

  def cli(*args)
    Open3.capture3(RbConfig.ruby, File.expand_path("../../exe/suada", __dir__), *args, chdir: @dir)
  end

  it "creates a deck and builds a deterministic, notes-free distribution" do
    expect(cli("new", "demo", "--theme", "dark").last.exitstatus).to eq(0)
    path = "demo/deck.md"
    expect(cli("build", path, "-o", "first").last.exitstatus).to eq(0)
    expect(cli("build", path, "-o", "second").last.exitstatus).to eq(0)
    manifest = JSON.parse(File.read(File.join(@dir, "first/manifest.json")))
    expect(manifest.fetch("slideCount")).to eq(manifest.fetch("slides").size)
    files = Dir.glob("**/*", base: File.join(@dir, "first")).reject { |f| File.directory?(File.join(@dir, "first", f)) }
    expect(files).to include("index.html", "viewer.js", manifest.fetch("slides").first.fetch("src"))
    expect(files).not_to include("notes.json")
    files.each do |f|
      expect(File.binread(File.join(@dir, "first", f))).to eq(File.binread(File.join(@dir, "second", f)))
    end
  end

  it "reports invalid commands and missing inputs with distinct exit codes" do
    expect(cli("unknown").last.exitstatus).to eq(2)
    expect(cli("build", "missing.md").last.exitstatus).to eq(1)
  end

  it "explains layout selection and checks private content before running a publisher" do
    File.write(File.join(@dir, "deck.md"), "# Talk\n\n<!-- private speaker note -->\n\n<!-- remember the closing question -->\n")
    expect(cli("build").last.exitstatus).to eq(0)
    explanation, _, status = cli("layouts", "--explain", "talk")
    expect(status.exitstatus).to eq(0)
    expect(explanation).to include("default")
    expect(cli("publish", "--", RbConfig.ruby, "-e", "exit 7").last.exitstatus).to eq(7)
    File.write(File.join(@dir, "dist/leak.txt"), "private speaker note")
    expect(cli("publish", "--", RbConfig.ruby, "-e", "exit 7").last.exitstatus).to eq(1)
  end
end
