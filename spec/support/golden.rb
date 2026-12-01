# frozen_string_literal: true

module Golden
  def expect_deck_golden(fixture)
    Dir.mktmpdir do |out|
      Suada.build(File.join(fixture, "deck.md"), out:)
      expected = File.join(fixture, "expected")
      paths = ["manifest.json", *Dir.glob("slides/*.html", base: out).sort]
      if ENV["UPDATE_GOLDEN"] == "1"
        paths.each do |rel|
          FileUtils.mkdir_p(File.dirname(File.join(expected, rel)))
          FileUtils.cp(File.join(out, rel), File.join(expected, rel))
        end
      end
      expect(Dir.glob("**/*", base: expected).select { |rel| File.file?(File.join(expected, rel)) }.sort).to eq(paths.sort)
      paths.each { |rel| expect(File.binread(File.join(out, rel))).to eq(File.binread(File.join(expected, rel))), rel }
    end
  end
end
