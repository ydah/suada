# frozen_string_literal: true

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

  it "shows the code of a cell only if Quarto does" do
    cell = ->(options, head = "") { slides("#{head}## A\n\nText\n\n```{r}\n#{options}x <- 1\n```\n").fetch(0).include?("```r\nx <- 1\n```") }
    expect([cell.call(""), cell.call("#| echo: true\n"), cell.call("", "---\nexecute:\n  echo: true\n---\n"), cell.call("#| include: false\n", "---\nexecute:\n  echo: true\n---\n")]).to eq([false, true, true, false])
  end

  it "rewrites callouts, spans, shortcodes and pages from the Web and keeps code as it is" do
    text = "## A\n\n::: {.callout-warning}\n## Stop\nRead\n\nthis\n:::\n\n[red]{style=\"color:red\"} [m]{.mark} {{< fa home >}}`[x]{.y}` [l](https://a.test){target=\"_blank\"}\n\n" \
           "{{< video https://a.test/v >}}\n\n<iframe src=\"https://a.test/p\" title=\"Page\"></iframe>\n"
    expect(slides(text).fetch(0)).to include("> [!WARNING] Stop\n> Read\n>\n> this", "red ==m== `[x]{.y}` [l](https://a.test)", "[Video](https://a.test/v)", "[Page](https://a.test/p)")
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
