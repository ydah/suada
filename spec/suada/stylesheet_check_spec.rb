# frozen_string_literal: true

require "tmpdir"
require "suada/lint"

RSpec.describe Suada::StylesheetCheck do
  {
    "h1 {\n  color red;\n  margin: 0\n}" => [[2, "'color' needs a colon and a value"]],
    "h1 {\r\n  color: red\r\n  margin: 0\r\n}" => [[3, "a semicolon is missing before 'margin'"]],
    "h1 {\n  color： red;\n}" => [[2, "'color：' needs a colon and a value"]],
    "h1 { color: red;\np { color: blue }" => [[1, "'{' is not closed"]],
    "h1 {\n  width: calc(1px;\n}\np { margin: 0 }" => [[2, "'calc(' is not closed"]],
    "h1 { color: red }\n}\np { color: blue }" => [[2, "'}' closes nothing"]],
    "h1 {\n  font-family: \"A;\n}" => [[2, "a quotation mark is not closed"]],
    "// title\nh1 {\n  // red\n  color: red;\n}" => [[1, /write notes as/], [3, /write notes as/]]
  }.each do |css, mistakes|
    it("reports #{css.inspect}") { expect(described_class.run(css)).to match(mistakes) }
  end

  [
    "h1 { color: red; & b { margin: 0 } a:hover { color: red } .x:hover { color: red } }",
    ":root { --a: { x: y }; --b:; --c: a:b }\n@media (min-width: 1px) { a::before { content: \"{;\"; } }",
    "@import url(//a.test/b.css);\n@font-face { src: url(data:font/woff2;base64,AA==) }\na { ; background: url( http://a.test/b ) ; ; }",
    "/* color red */ @page :first { margin: 0 } a { *zoom: 1; filter: progid:DXImageTransform.Microsoft.gradient(enabled=false) }", ""
  ].each do |css|
    it("accepts #{css.inspect}") { expect(described_class.run(css)).to eq([]) }
  end

  it "reads the deck's own files and leaves the built-in styles out" do
    Dir.mktmpdir do |dir|
      Dir.mkdir(File.join(dir, "css"))
      file = File.join(dir, "css", "local.css")
      File.write(file, "h1 { color red }\n")
      File.write(File.join(dir, "deck.md"), "---\ntheme: light\n---\n# A\n")
      deck = Suada.compile(File.join(dir, "deck.md"))
      rows = Suada::Lint.send(:broken_styles, deck, File.join(dir, ""))
      expect(rows).to eq([{ "rule" => "broken-style", "message" => "'color' needs a colon and a value", "file" => file, "line" => 1 }])
      expect(Suada::Lint.send(:broken_styles, deck, File.join(dir, "other", ""))).to eq([])
    end
  end
end
