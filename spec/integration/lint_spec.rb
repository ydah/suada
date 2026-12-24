# frozen_string_literal: true

require "tmpdir"
require "suada/lint"

RSpec.describe Suada::Lint do
  it "checks computed text, image descriptions, and configurable severities in Chrome" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, "# Presentation\n\nSmall text with a [link](#presentaton) and [another](#presentation)\n\n![](image.svg)\n")
      File.write(File.join(dir, "image.svg"), '<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"></svg>')
      File.write(File.join(dir, "suada.yml"), "lint:\n  missing-alt: error\n  contrast: off\n")
      Dir.mkdir(File.join(dir, "css"))
      File.write(File.join(dir, "css", "custom.css"), ".suada-slide {background: #aaa; color: #bbb; font-size: 16px}")
      deck = Suada::Pipeline::Session.new(path, preview: true).compile
      reports = described_class.run(deck, path)
      findings = reports.to_h { |report| [report.code, report.severity] }

      expect(findings).to include("SU0802" => "warning", "SU0804" => "error")
      expect(findings).not_to have_key("SU0803")
      expect(reports.select { |report| report.code == "SU0815" }).to contain_exactly(
        an_object_having_attributes(severity: "warning", line: 3, slide_number: 1, message: "unknown destination #presentaton", help: /\Adid you mean 'presentation'\?/)
      )
    end
  end

  it "fits a large image below the text in every built-in theme" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(File.join(dir, "image.svg"), '<svg xmlns="http://www.w3.org/2000/svg" width="6000" height="4000"></svg>')
      %w[light dark talk].each do |theme|
        File.write(path, "---\ntheme: #{theme}\n---\n# Alone\n\n![Large](image.svg)\n\n---\n\n# With text\n\nBody\n\n![Large](image.svg)\n")
        reports = described_class.run(Suada::Pipeline::Session.new(path, preview: true).compile, path)
        expect(reports.map(&:message)).to eq([]), theme
      end
    end
  end
end
