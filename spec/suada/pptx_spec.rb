# frozen_string_literal: true

require "suada/cli"
require "suada/pptx"
require "tmpdir"
require "zip"

RSpec.describe Suada::Pptx do
  it "writes complete parts while other threads wake the one that exports" do
    Dir.mktmpdir do |dir|
      File.write("#{dir}/deck.md", "# A\n")
      deck = Suada.compile("#{dir}/deck.md")
      slide = deck.slides.first
      random = Random.new(1)
      xml, image = [20_000, 300_000].map { |size| random.bytes(size) }
      allow(described_class).to receive(:each_slide).and_yield(slide, slide.steps.first, xml, [image], {})
      exporter = Thread.current
      noise = Thread.new { loop { [exporter.wakeup, Thread.pass] } }
      parts = Array.new(20) do |index|
        described_class.write(deck, "#{dir}/deck.md", "#{dir}/#{index}.pptx")
        Zip::File.open("#{dir}/#{index}.pptx") { |zip| %w[slides/slide1.xml media/image1.png].map { |name| zip.find_entry("ppt/#{name}").compressed_size } }
      end
      noise.kill.join
      expect(parts.uniq.size).to eq(1)
      Zip::File.open("#{dir}/0.pptx") { |zip| expect([zip.read("ppt/slides/slide1.xml"), zip.read("ppt/media/image1.png")] == [xml, image]).to be(true) }
    ensure
      noise&.kill
    end
  end
end
