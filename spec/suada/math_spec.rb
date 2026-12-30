# frozen_string_literal: true

require "tmpdir"
require "suada"

RSpec.describe "MathML" do
  it "renders both forms at build time and keeps the outer powers' terms when expanding a square" do
    slides = Suada.compile(File.expand_path("../fixtures/decks/math/deck.md", __dir__)).slides
    first, second = Nokogiri::HTML5.fragment(slides.first.html).css("section").to_a
    expect(first.at_css('math[display="inline"] msub').text).to eq("xi")
    expect(first.at_css("code").text).to eq("$x_i$")
    old = first.at_css('math[display="block"]')
    expanded = second.at_css('math[display="block"]')
    expect(old.css("msup > mrow > mi").map(&:text)).to eq(%w[a b])
    variables = old.css("mi").map { |node| node["data-k"] }
    expect(variables).to all(be_a(String))
    expect(expanded.css("msup > mi").map { |node| node["data-k"] }).to eq(variables)
    expect(expanded.css("mi").map { |node| node["data-k"] }.uniq.size).to eq(4)
    expect(expanded.at_css("msup > mn")["data-k"]).to eq(old.at_css("msup > mn")["data-k"])
  end

  def render(source)
    Suada::Parser::MathML.new(source, "deck.md", 3).render("inline")
  end

  it "builds nested fractions, roots, subscripts, superscripts and escaped operators" do
    formula = Nokogiri::HTML5.fragment(render('\frac{\sqrt{a_1^2}}{α}<b'))
    expect(formula.at_css("mfrac > mrow > msqrt msubsup").text).to eq("a12")
    expect(formula.css("mo").map(&:text)).to eq(["<"])
  end

  it "places limits around operators and aligns the rows of an environment" do
    sum = Nokogiri::HTML5.fragment(render('\\sum_{i=1}^{n} x_i + \\int_0^1'))
    expect(sum.at_css("munderover > mo").text).to eq("∑")
    expect(sum.at_css("msubsup > mo").text).to eq("∫")

    rows = Nokogiri::HTML5.fragment(render('\\begin{aligned} a &= b \\\\ &= c \\\\ \\end{aligned}')).css("mtr")
    expect(rows.map { |row| row.css("mtd").map(&:text) }).to eq([["a", "=b"], ["", "=c"]])
    expect(rows.first.css("mtd").map { |cell| cell["style"][/text-align:(\w+)/, 1] }).to eq(%w[right left])

    cases = Nokogiri::HTML5.fragment(render('\\begin{cases} x & \\text{if } x < 0 \\end{cases}'))
    expect(cases.css("mo").first.text).to eq("{")
    expect(cases.at_css("mtext").text).to eq("if\u00A0")
  end

  it "maps letter styles to Unicode and spaces function names and signs as TeX does" do
    expect(Nokogiri::HTML5.fragment(render('\\mathbb{RA}\\mathbf{x1}\\mathcal{LA}')).text).to eq("ℝ𝔸𝐱𝟏ℒ𝒜")
    expect(render('n \\log n')).to include(%(<mi>n</mi><mspace width="0.17em"></mspace><mo lspace="0"))
    gap = '<mspace width="0.17em"></mspace>'
    { '\\log_2 n' => "</msub>#{gap}<mi>n", '\\sin^2 \\log x' => "</msup>#{gap}<mo", '\\log_2(n)' => "</msub><mrow>", '{\\max_i} x' => "</munder></mrow><mi>" }.each { |code, part| expect(render(code)).to(include(part).and(include('rspace="0"')), code) }
    expect(render('a = -b')).to include('<mo form="prefix">−</mo>')
    expect(render('[0, 1)')).to include('<mo stretchy="false">[</mo>').and include('<mo stretchy="false">)</mo>')
    ['\\lfloor x \\rfloor', '\\{x\\}', '\\langle u, v \\rangle', '\\left( x \\right)', 'a \\pmod{n}'].each { |code| expect(render(code).scan('<mo stretchy="false">').size).to eq(2), code }
    ['\\lfloor \\frac{n}{2} \\rfloor', '\\left( \\frac{n}{2} \\right)', '\\{\\sum x\\}'].each { |code| expect(render(code)).not_to include('stretchy="false"'), code }
    expect(render('(\\frac{a}{b}) (\\sum x) (\\int f)').scan("<mo>(</mo>").size).to eq(3)
  end

  it "applies a letter style to commands and keeps the slant of bold symbols" do
    text = ->(source) { Nokogiri::HTML5.fragment(render(source)).text }
    expect(text.call('\\boldsymbol{\\theta}_1 \\bm{Ax = 12\\nabla}')).to eq("𝜽1𝑨𝒙=𝟏𝟐𝜵")
    expect(text.call('\\mathbf{\\theta x}\\mathbf y\\mathbf{\\&}\\mathrm{\\mu m}\\text{50\\%}')).to eq("θ𝐱𝐲&μm50%")
    expect(render('\\mathrm{\\mu m}').scan('mathvariant="normal"').size).to eq(2)
  end

  it "accepts the older and shorter names of letter styles" do
    text = ->(source) { Nokogiri::HTML5.fragment(render(source)).text }
    expect(text.call('{\\bf v}x \\mathscr{L} \\mathfrak{gC} \\mathtt{a1} \\mbox{a b}')).to eq("𝐯xℒ𝔤ℭ𝚊𝟷a\u00A0b")
    expect(render('{\\rm Ab}x').scan('mathvariant="normal"').size).to eq(2)
    expect(render('\\textbf{a <b}')).to include(%(<mtext style="font-weight:bold">a\u00A0&lt;b</mtext>))
  end

  it "places limits as the source asks, stacks lines and labels arrows" do
    formula = ->(source) { Nokogiri::HTML5.fragment(render(source)) }
    expect(formula.call('\\int\\limits_0^1').at_css("munderover > mo")["movablelimits"]).to eq("false")
    expect(formula.call('\\sum\\nolimits_0^1').at_css("msubsup > mo").text).to eq("∑")
    expect(formula.call('\\operatorname*{arg\\,max}_x').at_css("munder > mo").text).to eq("arg\u2009max")
    expect(formula.call('\\sum_{\\substack{i \\\\ j}} x').css("munder mtr").map(&:text)).to eq(%w[i j])
    expect(formula.call('A \\xrightarrow[g]{f} B').at_css("munderover").element_children.map(&:text)).to eq(%w[→ g f])
    expect(formula.call('a \\not\\in b \\not= c \\not< d').css("mo").map(&:text)).to eq(%w[∉ ≠ ≮])
    expect { render('\\substack{a') }.to raise_error(Suada::BuildError, /missing '}'/)
    expect { render('\\hspace{1em;color:red}') }.to raise_error(Suada::BuildError, /unsupported math space/)
  end

  it "gives each script, accent and fraction one element for a part that holds several" do
    count = ->(source, tag) { Nokogiri::HTML5.fragment(render(source)).at_css(tag).element_children.size }
    expect(["\\hat\\bf xy", "\\hat\\rm", "\\hat{x}\\limits", "\\hat\\pmod n"].map { |source| count.call(source, "mover") }).to all(eq(2))
    expect(["\\frac{a}\\mod", "\\frac{a}\\it xy"].map { |source| count.call(source, "mfrac") }).to all(eq(2))
  end

  it "breaks a display formula into centered lines at full size" do
    formula = Nokogiri::HTML5.fragment(Suada::Parser::MathML.new('\\frac{a}{b} \\\\ c \\\\', "deck.md", 3).render("block"))
    expect(formula.css('mtable[displaystyle="true"] mtr').map(&:text)).to eq(%w[ab c])
    expect(render('\\begin{gathered} a \\end{gathered}')).to include('<mtable displaystyle="true">')
    expect(render('\\begin{matrix} a \\end{matrix}')).to include("<mtable><mtr>")
  end

  it "reads the older fractions and leaves the labels of a paper out" do
    parts = ->(source) { Nokogiri::HTML5.fragment(render(source)).at_css("mfrac").element_children.map(&:text) }
    expect([parts.call('x + {a+b \\over c}'), parts.call('{n \\choose k}')]).to eq([%w[a+b c], %w[n k]])
    expect(render('{n \\choose k}')).to include('<mfrac linethickness="0">')
    text = Nokogiri::HTML5.fragment(render('\\begin{equation} \\label{eq:a} a = \\cancel{b} \\nonumber \\tag{1} \\end{equation}')).text
    expect(text).to eq("a=b(1)")
    expect { render('a \\over') }.to raise_error(Suada::BuildError, /empty math/)
  end

  it "draws the lines of an array" do
    cells = Nokogiri::HTML5.fragment(render('\\begin{array}{|c|cr|} \\hline a & b & c \\\\ \\hline d & e & f \\\\ \\hline \\end{array}')).css("mtd")
    expect(cells.map { |cell| cell["style"].scan(/border-(\w+)/).join(" ") }).to eq(["top left", "top left", "top right", "top bottom left", "top bottom left", "top bottom right"])
    expect(render('\\begin{array}{cc} a & b \\end{array}')).not_to include("border")
  end

  it "keeps each size independent of the one before it" do
    sizes = Nokogiri::HTML5.fragment(render('{\\large x \\small y} \\Large z')).css("mrow[style]").map { |node| node["style"] }
    expect(sizes).to eq(["font-size:1.2em", "font-size:0.75em", "font-size:1.44em"])
  end

  it "colors one term or the rest of a group" do
    colored = ->(source) { Nokogiri::HTML5.fragment(render(source)).css('mrow[style^="color:"]').map { |node| [node["style"], node.text] } }
    expect(colored.call('a \\textcolor{red}{x^2} b')).to eq([["color:red", "x2"]])
    expect(colored.call('\\frac{\\color{#c00} a + b}{c} d')).to eq([["color:#c00", "a+b"]])
    expect(colored.call('(\\color{red} a \\color{black})')).to eq([["color:red", "a"], ["color:black", ""]])
    expect(colored.call('\\textcolor{darkgray}{x}')).to eq([["color:darkgray", "x"]])
    expect { render('\\color{redd} x') }.to raise_error(Suada::BuildError, /unsupported math color 'redd'/) { |error| expect(error.help).to include("'red'") }
  end

  it "accepts a script without a base" do
    expect(render("^2 a")).to include("<msup><mrow></mrow><mn>2</mn></msup><mi>a</mi>")
    expect(render("\\LaTeX")).to include("<mtext>LaTeX</mtext>")
  end

  it "explains unknown commands, misplaced alignment and unfinished environments" do
    { '\\sigm' => "did you mean 'sigma'", 'a \\\\ b' => '\\begin{aligned}', '\\begin{pmatrx} a \\end{pmatrx}' => "did you mean 'pmatrix'",
      '\\begin{cases} a' => "delimiters", '\\left( a' => "delimiters", '\\text x' => '\\text{…}' }.each do |source, help|
      expect { render(source) }.to raise_error(Suada::BuildError) { |error| expect(error.help).to include(help) }
    end
  end

  it "accepts a math fence and rejects display math that does not end" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, "# A\n\n```math\na\n+ b\n```\n")
      expect(Nokogiri::HTML5.fragment(Suada.compile(path).slides.first.html).at_css('p > math[display="block"]').text).to eq("a+b")
      File.write(path, "# A\n\n$$\na\n\n+ b\n")
      expect { Suada.compile(path) }.to raise_error(Suada::BuildError, /display math is cut off/) { |error| expect(error.line).to eq(3) }
      File.write(path, "# A\n\n```math\na\n\\oops\n```\n")
      expect { Suada.compile(path) }.to raise_error(Suada::BuildError) { |error| expect(error.line).to eq(5) }
    end
  end

  it "reads the lines of display math that look like a list, a quote or a heading" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      formulas = ->(text) { File.write(path, "# A\n\n#{text}\n") && Suada.compile(path).slides.map { |slide| Nokogiri::HTML5.fragment(slide.html).css('p > math[display="block"]').map(&:text) } }
      ["- b", "+ b", "* b", "> b", "=\nb", "\nb"].each { |line| expect(formulas.call("Text\n$$\na\n#{line}\n$$")).to eq([["a#{line.tr('-', '−').delete(" \n")}"]]) }
      expect(formulas.call("::: {slot=body}\n$$\n- a\n$$\n:::")).to eq([["−a"]])
      expect(formulas.call("```text\n$$\n- a\n$$\n```\n\n<!--\n$$\n- a\n$$\n-->\n\n$$\n- c\n$$")).to eq([["−c"]])
      expect(formulas.call("$$\n- a\n$$\n\n---\n\n# B\n\n$$\nb\n$$")).to eq([["−a"], ["b"]])
      expect(formulas.call("$$\na $$\n\n- Text\n\n$$\nb\n$$")).to eq([%w[a b]])
      expect { formulas.call("$$\n- a\n\\oops\n$$") }.to raise_error(Suada::BuildError) { |error| expect(error.line).to eq(5) }
      expect { formulas.call("$$\n- a\n---\n$$\nb\n$$") }.to raise_error(Suada::BuildError, /display math is cut off/)
    end
  end

  it "reads formulas inside lists and quotes and keeps a code block that shows one" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      page = ->(text) { File.write(path, "# A\n\n#{text}\n") && Nokogiri::HTML5.fragment(Suada.compile(path).slides.first.html) }
      { "- A\n\n  $$\n  a\n  + b\n  $$" => "li", "1. A\n   - B\n\n     $$\n     a\n\n     + b\n     $$" => "li li", "> $$\n> a\n>\n> + b\n> $$" => "blockquote",
        "- A\n\n  ```math\n  a + b\n  ```" => "li", " $$\n a\n + b\n $$" => ".slot-body" }.each do |text, parent|
        expect(page.call(text).css("#{parent} > p > math[display='block']").map(&:text)).to eq(["a+b"]), text
      end
      expect(page.call("Text\n\n    $$\n    - a\n    $$").at_css("code").text).to eq("$$\n- a\n$$\n")
      # Blank lines must not multiply the ways to read a formula that does not end.
      expect { page.call("$$\na#{"\n" * 99}b") }.to raise_error(Suada::BuildError, /display math is cut off/)
      ["- A\n\n  $$\n  - a\n  \\oops\n  $$", "- A\n\n  ```math\n  a\n  \\oops\n  ```"].each do |text|
        expect { page.call(text) }.to raise_error(Suada::BuildError, /oops/) { |error| expect(error.line).to eq(7) }
      end
    end
  end

  it "reads the symbols that commands draw when they are typed" do
    expect(render("…°⟨†⟩⇒·")).to include("…", "°", "⟨", "†", "⟩", "⇒", "·")
  end

  it "reports malformed scripts, unclosed groups and excessive nesting as build errors" do
    ["x^", "x^2^3", "{a", "(a+b", ("{" * 67) + "a" + ("}" * 67)].each do |source|
      expect { render(source) }.to raise_error(Suada::BuildError)
    end
  end
end
