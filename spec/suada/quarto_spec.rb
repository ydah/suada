# frozen_string_literal: true

require "timeout"
require "tmpdir"
require "suada/cli"
require "suada/migration"

RSpec.describe Suada::Migration::Quarto do
  around { |example| Dir.mktmpdir { |dir| (@dir = dir) && example.run } }

  def convert(text)
    path = File.join(@dir, "slides.qmd")
    File.write(path, text)
    Suada::Migration.run(path, from: "quarto", dry_run: true)
  end

  def slides(text) = convert(text).split("\n---\n\n").drop(1).map(&:strip)

  it "converts a presentation that then compiles" do
    deck = convert(<<~'MARKDOWN')
      ---
      title: "The *Report*"
      subtitle: Sales
      author: [{name: Ada}, Bo]
      date: today
      format:
        revealjs:
          theme: [moon, own.scss]
          slide-number: c/t
          footer: "Team [X](https://x.test)"
      ---

      # Part

      ## Split {#split .smaller background-color="white"}

      Before

      :::: {.columns}
      ::: {.column width="40%"}
      - One
      :::

      ::: {.column width="60%"}
      ![A "chart"](a.svg){width=2in fig-alt="Bars"}
      :::
      ::::

      ::: notes
      Say hello.
      :::

      ## List

      ::: {.incremental}
      - a
      - b
      :::

      ---

      ```{.python code-line-numbers="1|2-9" filename="a.py"}
      # one
      two()
      ```
    MARKDOWN
    expect(deck).to eq(<<~'MARKDOWN')
      ---
      title: "The Report"
      author: "Ada, Bo"
      theme: dark
      footer: "Team X"
      page_numbers: true
      progress: true
      ---

      <!-- {"layout":"center"} -->
      # The Report

      Sales

      Ada, Bo

      ---

      <!-- {"layout":"center"} -->
      # Part

      ---

      <!-- {"key":"split","layout":"columns","widths":"2:3","background":"#ffffff","font_size":24} -->
      ## Split

      ::: {slot=left}
      Before

      - One
      :::

      ::: {slot=right}
      ![Bars](a.svg "A 'chart'"){width=192px}
      :::

      <!--
      Say hello.
      -->

      ---

      <!-- {"reveal":true} -->
      ## List

      - a
      - b

      ---

      <!-- {"layout":"untitled"} -->
      ```python {title="a.py" focus=1|2-2}
      # one
      two()
      ```
    MARKDOWN
    File.write(File.join(@dir, "a.svg"), '<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40"></svg>')
    File.write(File.join(@dir, "deck.md"), deck)
    expect(Suada.diagnostics(File.join(@dir, "deck.md")).map(&:message)).to eq([])
  end

  it "makes a step of each pause and fragment" do
    text = "## A\n\none\n\n. . .\n\ntwo\n\n::: {.fragment}\nthree\n:::\n\nfour\n"
    steps = slides(text).fetch(0).split("\n\n+++\n\n").map { |step| step.scan(/^\w+$/) }
    expect(steps).to eq([%w[one], %w[one two four], %w[one two three four]])
  end

  it "puts the lines of code in the order of the fragments" do
    code = "```{.js code-line-numbers=\"1|2|1-2\"}\na\nb\n```"
    shown = ->(*parts) { slides("## A\n\n#{parts.join("\n\n")}\n").fetch(0).split("\n\n+++\n\n").map { |step| step.scan(/P\d|(?<=focus=)[^}]+/).join(" ") } }
    first, last = %w[P1 P2].map { |text| "::: {.fragment}\n#{text}\n:::" }
    expect(shown.call(code)).to eq(["1|2|1-2"])
    expect(shown.call(first, code, last)).to eq(["1", "P1 1|2|1-2", "P1 1-2 P2"])
    expect(slides("## A\n\n::: {.incremental}\n- a\n- b\n:::\n\n#{code}\n").fetch(0)).to include('"reveal":true', "focus=1|2|1-2")
  end

  it "follows the order of fragments and hides those that fade out" do
    shown = lambda do |*names|
      text = names.each_with_index.map { |name, i| "::: {.fragment #{name}}\np#{i}\n:::" }.join("\n\n")
      slides("## A\n\n#{text}\n").fetch(0).split("\n\n+++\n\n").map { |step| step.scan(/p\d/).join }
    end
    expect(shown.call("fragment-index=20", 'fragment-index="3"', "", "fragment-index=3")).to eq(["", "p1p3", "p0p1p3", "p0p1p2p3"])
    expect(shown.call(".fade-out", ".fade-in-then-out", "")).to eq(["p0", "", "p1", "p2"])
    late = slides("## A\n\n::: {.fragment .fade-out}\none\n\n. . .\n\ntwo\n:::\n\n::: {.fragment}\nend\n:::\n").fetch(0)
    expect(late.split("\n\n+++\n\n").map { |step| step.scan(/one|two|end/) }).to eq([%w[one], %w[one two], %w[end]])
    text = "## A\n\n::: {.x}\none\n:::\n\n![](a.png){.fragment width=50%}\n\n[two]{.fragment}\n\nthree [four]{.fragment}\n"
    expect(slides(text).fetch(0).split("\n\n+++\n\n").map { |step| step.scan(/one|a\.png|two|four/) }).to eq([%w[one four], %w[one a.png four], %w[one a.png two four]])
  end

  it "shows the code of a cell only if Quarto does" do
    cell = ->(options, head = "") { slides("#{head}## A\n\nText\n\n```{r}\n#{options}x <- 1\n```\n").fetch(0).include?("```r\nx <- 1\n```") }
    expect([cell.call(""), cell.call("#| echo: true\n"), cell.call("", "---\nexecute:\n  echo: true\n---\n"), cell.call("#| include: false\n", "---\nexecute:\n  echo: true\n---\n")]).to eq([false, true, true, false])
  end

  it "rewrites callouts, spans, shortcodes and pages from the Web and keeps code as it is" do
    text = "## A\n\n::: {.callout-warning}\n## Stop\nRead\n\nthis\n:::\n\n[red]{style=\"color:red\"} [m]{.mark} {{< fa home >}}`[x]{.y}` [l](https://a.test){target=\"_blank\"}\n\n" \
           "{{< video https://a.test/v >}}\n\n<iframe src=\"https://a.test/p\" title=\"Page\"></iframe>\n"
    expect(slides(text).fetch(0)).to include("> [!WARNING] Stop\n> Read\n>\n> this", "red ==m== `[x]{.y}` [l](https://a.test)", "[Video](https://a.test/v)", "[Page](https://a.test/p)")
  end

  it "moves what two slides in a row share when both animate" do
    found = slides("## A {auto-animate=\"true\"}\n\n- One\n\n## A {auto-animate=true}\n\n- One\n- Two\n\n## B\n\n## B {auto-animate=\"true\"}\n\nText\n")
    expect(found.map { |slide| slide.include?('"transition":"morph"') }).to eq([false, true, false, false])
  end

  it "keeps the color of a slide by its name" do
    found = slides("## A {background-color=\"aquamarine\"}\n\n## B {data-background=\"silver\"}\n\n## C {background-color=\"var(--x)\"}\n")
    expect(found.map { |slide| slide[/"background":"([^"]*)"/, 1] }).to eq(["#7fffd4", "#c0c0c0", nil])
  end

  it "converts letters below and above the line only where Quarto does" do
    text = "## CO~2~\n\nH~2~O, 10^-3^ mol, ~~gone~~, `a~b~c ^x^`, $x^2 y^2$, A ^ B ^ C, \\~2~, [^1] and [^2]\n\nhttps://a.test/~b/~c ~/d,~/e\n"
    expect(slides(text).fetch(0)).to eq("## CO<sub>2</sub>\n\nH<sub>2</sub>O, 10<sup>-3</sup> mol, ~~gone~~, `a~b~c ^x^`, $x^2 y^2$, A ^ B ^ C, \\~2~, [^1] and [^2]\n\nhttps://a.test/~b/~c ~/d,~/e")
  end

  it "writes what a shortcode stands for and keeps those of extensions for lint" do
    text = "---\ninfo:\n  repo: a/b\n---\n## A\n\n{{< video https://a.test/v\n  title=\"Talk\"\n>}} {{< video a.mp4 >}} {{< youtube abc >}} {{< meta info.repo >}} {{< own 1 >}}\n\n```md\n{{{< fa x >}}}\n```\n"
    expect(slides(text).fetch(0)).to include("[Talk](https://a.test/v) ![Video](a.mp4) [YouTube](https://www.youtube.com/watch?v=abc) a/b {{< own 1 >}}", "```md\n{{< fa x >}}\n```")
  end

  it "keeps two equal columns and gives more than three no columns" do
    column = "::: {.column}\nSame\n:::\n"
    expect(slides("## A\n\n:::: {.columns}\n#{column * 2}::::\n").fetch(0).scan("Same").size).to eq(2)
    expect(slides("## A\n\n:::: {.columns}\n#{column * 4}::::\n").fetch(0)).not_to include("slot=")
  end

  it "shows the code of cells for which any setting asks" do
    cell = "## A\n\n```{r}\nprint(1)\n```\n"
    ["echo: true", "execute:\n  echo: true", "format:\n  revealjs:\n    echo: true", "knitr:\n  opts_chunk:\n    echo: true"].each { |setting| expect(slides("---\n#{setting}\n---\n#{cell}").last).to include("```r\nprint(1)"), setting }
    ["execute:\n  echo: false\necho: true", "knitr: a\nexecute: b"].each { |setting| expect(slides("---\n#{setting}\n---\n#{cell}").last).to eq("## A"), setting }
    live = ["{webr-r}\n1", "{webr}\n2", "{pyodide-python}\n3", "{webr-r}\n#| context: setup\n4", "{webr}\n#| check: true\n5"].map { |code| "```#{code}\n```\n" }.join("\n")
    expect(slides("## A\n\n#{live}").first).to eq("## A\n\n```r\n1\n```\n\n```r\n2\n```\n\n```python\n3\n```")
  end

  it "takes braces and brackets for attributes only where Quarto does" do
    {
      "$\\sqrt[3]{x}$ costs $5, not $6 [w]{.red}" => "$\\sqrt[3]{x}$ costs $5, not $6 w", "$$\n\\sqrt[n]{b}\n$$" => "$$\n\\sqrt[n]{b}\n$$",
      "`<!-- a -->` b <!-- c -->" => "`<!-- a -->` b", "~~~python\n# one\n## two\n~~~" => "```python\n# one\n## two\n```"
    }.each { |text, after| expect(slides("## A\n\n#{text}\n").first).to eq("## A\n\n#{after}"), text }
    { "Hello [World]{.red}" => "Hello World", "The set {1, 2}" => "The set {1, 2}", "A {#sec-a .x}" => "A", "A {-}" => "A" }.each { |title, after| expect(slides("## #{title}\n\nX\n").first).to end_with("## #{after}\n\nX") }
  end

  it "keeps the words of titles and reads the settings of a format from an extension" do
    text = "---\ntitle: Why x < 5 and **y** > `3`, simple\nformat:\n  clean-revealjs:\n    footer: '&nbsp;A &bull; <b>B</b>'\n---\n## A\n"
    expect(convert(text)).to include('title: "Why x < 5 and y > 3, simple"', 'footer: "A • B"')
  end

  it "converts a long line in a short time" do
    text = "## A\n\n{{< a#{' ' * 20_000}\n\n#{'[x]' * 5000}\n"
    expect(Timeout.timeout(20) { slides(text).size }).to eq(1)
  end

  it "reads other files in the folder and refuses the rest" do
    File.write(File.join(@dir, "part.qmd"), "---\ntitle: No\n---\n## Part\n")
    expect(slides("{{< include part.qmd >}}\n\n```{r}\n#| child: \"part.qmd\"\n```\n")).to eq(["## Part"] * 2)
    expect { convert("{{< include ../a.qmd >}}\n") }.to raise_error(Suada::BuildError, "cannot include '../a.qmd'")
    File.write(File.join(@dir, "loop.qmd"), "{{< include loop.qmd >}}\n")
    expect { convert("{{< include loop.qmd >}}\n") }.to raise_error(Suada::BuildError, /cannot include/)
  end

  it "is the advice for a presentation that is not converted yet, as for Marp and Slidev" do
    path = File.join(@dir, "slides.qmd")
    advice = ["format:\n  revealjs: default", "colorSchema: dark", "marp: true", "subtitle: Sales"].map do |setting|
      File.write(path, "---\n#{setting}\n---\n# A\n")
      Suada.diagnostics(path).fetch(0).help
    end
    expect(advice).to match([/--from quarto -o NEW/, /--from slidev -o NEW/, /--from marp -o NEW/, /below the heading/])
  end

  it "says how many cells had output" do
    path = File.join(@dir, "slides.qmd")
    File.write(path, "---\nformat:\n  revealjs:\n    theme: [default, own.scss]\n---\n## A\n\n```{r}\nplot(1)\n```\n\n```{r}\n#| include: false\nx\n```\n\n```{python}\n1\n```\n\nIt is `r Sys.Date()`.\n")
    expect { Suada::CLI.start(["migrate", path, "--from", "quarto", "-o", File.join(@dir, "deck.md")]) }.to output(/^left out: the output of 3 code cells, theme 'own\.scss'\./).to_stdout
  end
end
