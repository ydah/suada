# frozen_string_literal: true

require "json"
require "nokogiri"
require "open3"
require "tmpdir"
require "suada/cli"

RSpec.describe "the documentation site" do
  it "links the tutorial to the layout reference and builds each gallery deck" do
    Dir.mktmpdir do |dir|
      script = File.expand_path("../../site/build.rb", __dir__)
      output, status = Open3.capture2e(RbConfig.ruby, script, dir)
      expect(status.success?).to be(true), output

      path = ->(name) { File.join(dir, name) }
      landing = Nokogiri::HTML5(File.read(path.call("index.html")))
      expect(landing.at_css("a.guide")["href"]).to eq("./docs/")
      tutorial = Nokogiri::HTML5(File.read(path.call("docs/index.html")))
      expect(tutorial.at_css('a[href="syntax.html#layout-contracts"]')).not_to be_nil
      reference = Nokogiri::HTML5(File.read(path.call("docs/syntax.html")))
      expect(reference.at_css("#layout-contracts").text).to eq("Layout contracts")

      cli = Nokogiri::HTML5(File.read(path.call("docs/cli.html")))
      expect(cli.css("h2").map(&:text)).to match_array(Suada::CLI::COMMANDS.keys.map { |name| "suada #{name}" })

      guides = Dir[File.expand_path("../../docs/*.md", __dir__)].map { |f| File.basename(f, ".md") + ".html" }
      expect(tutorial.css(".doc-nav a").map { |a| a["href"] }).to match_array(guides)
      guides.each do |guide|
        page = Nokogiri::HTML5(File.read(path.call("docs/#{guide}")))
        page.css("article a[href]").each do |a|
          href = a["href"]
          next if href.match?(%r{\Ahttps?://})

          file, anchor = href.split("#", 2)
          destination = file.empty? ? page : Nokogiri::HTML5(File.read(path.call("docs/#{file}")))
          expect(destination.at_css("[id='#{anchor}']")).not_to be_nil, "#{guide} links to #{href}" if anchor
        end
      end
      expect(File.read(path.call("docs/e2e-checklist.html"))).to include("stage.html")
      gallery = Nokogiri::HTML5(File.read(path.call("gallery/index.html")))
      links = gallery.css(".example-title").map { |anchor| anchor["href"] }
      expect(links).to contain_exactly(*%w[eclipse/ motion/ motion-v2/ math/ content/ light/ dark/ talk/])
      links.each do |link|
        manifest = JSON.parse(File.read(path.call("gallery/#{link}manifest.json")))
        expect(manifest.fetch("slides")).not_to be_empty
      end
    end
  end
end
