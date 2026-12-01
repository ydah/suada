# frozen_string_literal: true

require "tmpdir"

RSpec.describe Suada::Emitter::Distribution do
  around do |example|
    Dir.mktmpdir do |dir|
      @path = File.join(dir, "deck.md")
      @out = File.join(dir, "dist")
      File.write(@path, "# One\n\n---\n\n# Two\n")
      example.run
    end
  end

  it "builds a readable distribution and removes obsolete generated slides" do
    Suada.build(@path, out: @out)
    expect(File.stat(@out).mode & 0o777).to eq(0o777 & ~File.umask)
    File.write(@path, "# One\n")
    Suada.build(@path, out: @out)
    expect(Dir.children(File.join(@out, "slides"))).to eq(["000-one.html"])
  end

  it "preserves unrelated files when replacing a previous build" do
    Suada.build(@path, out: @out)
    extra = File.join(@out, "slides", "my-source.md")
    File.write(extra, "keep this")
    expect { Suada.build(@path, out: @out) }.to raise_error(Suada::UsageError, /unrecognized file/)
    expect(File.read(extra)).to eq("keep this")
    expect(Dir.children(File.join(@out, "slides"))).to include("000-one.html")
  end

  it "upgrades a v1 distribution without taking ownership of a user's motion.js" do
    Suada.build(@path, out: @out)
    manifest_path = File.join(@out, "manifest.json")
    manifest = JSON.parse(File.read(manifest_path)).merge("version" => 1)
    File.write(manifest_path, JSON.generate(manifest))
    motion = File.join(@out, "motion.js")
    File.write(motion, "user script")
    expect { Suada.build(@path, out: @out) }.to raise_error(Suada::UsageError, /motion\.js/)
    expect(File.read(motion)).to eq("user script")
    File.unlink(motion)
    Suada.build(@path, out: @out)
    expect(JSON.parse(File.read(manifest_path)).fetch("version")).to eq(2)
    expect(File.read(motion)).to include("export async function transition")
  end
end
