# frozen_string_literal: true

require "tmpdir"
require "suada"

RSpec.describe "standard components" do
  def compile(markdown)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, markdown)
      Suada.compile(path)
    end
  end

  def render(name, body)
    deck = compile("# Example\n::: {use=#{name}}\n#{body}\n:::\n")
    Nokogiri::HTML5.fragment(deck.slides.first.html).at_css(".suada-#{name.split.first}")
  end

  it "preserves syntax highlighting and keyed content on each side of a comparison" do
    pair = render("compare", <<~MARKDOWN)
      ## Before

      ~~~ruby {compare=before}
      1 < 2
      ~~~

      ## After

      ~~~ruby {compare=after}
      1 < 3
      ~~~

      [Done]{k=result}
    MARKDOWN
    expect(pair.css("h2").map(&:text)).to eq(%w[Before After])
    expect(pair.at_css("div:first-child pre code").text.strip).to eq("1 < 2")
    expect(pair.at_css('pre[data-compare="after"] [data-change]').text).to eq("3")
    expect(pair.at_css('div:last-child [data-k="result"]').text).to eq("Done")
  end

  it "gives the metrics in columns one size at which each value fits on a line" do
    sizes = lambda do |values, settings = ""|
      slots = values.zip(values.size > 2 ? %w[left middle right] : %w[left right]).map { |value, slot| "::: {slot=#{slot}}\n::: {use=metric}\n#{value}\n\nCaption\n:::\n:::" }
      deck = compile(%(<!-- {"layout":"columns"#{settings}} -->\n# A\n\n#{slots.join("\n\n")}\n))
      Nokogiri::HTML5.fragment(deck.slides.first.html).css(".suada-metric").map { |metric| metric["style"].to_s[/\A--suada-fit: (\d+)px\z/, 1]&.to_i }
    end
    three = sizes.call(["¥4.82 億", "¥0.61 億", "-2.1%"])
    expect([three.uniq.size, three.first]).to match([1, be_between(70, 90)])
    expect(sizes.call(["¥4.82 億", "-2.1%"])).to all(be > 110)
    expect(sizes.call(["84%", "16%"])).to eq([nil, nil])
    expect(sizes.call(["¥4.82 億", "-2.1%"], ',"widths":"1:2"')).to all(be_between(70, 90))
    sentence = "We answer every call from a customer within one working day"
    expect(sizes.call([sentence, "84%"])).to eq([nil, nil])
    expect(render("metric", "1,234,567,890,123,456,789")["style"]).to be_nil
  end

  it "gives a pipeline of four or more stages the width of two even rows" do
    widths = lambda do |labels|
      html = compile("# A\n\n::: {use=pipeline}\n#{labels.map { |label| "- #{label}\n" }.join}:::\n").slides.first.html
      html.match(/suada-pipeline" style="--suada-row: ([\d.]+)em; --suada-half: ([\d.]+)em"/)&.captures&.map(&:to_f)
    end
    row, half = widths.call(%w[作業フォルダー ステージ 手元のリポジトリ 共有のリポジトリ])
    expect([row, half]).to match([be_between(33, 38), be_between(20, 24)])
    expect(widths.call(%w[Lexer Parser Emitter])).to be_nil
  end

  it "shows a list of metrics in a row at one size" do
    page = Nokogiri::HTML5.fragment(compile("# A\n\n::: {use=metric}\n- **¥4.82 億** 売上、`前年比` +12%\n- **¥0.61 億** 利益\n- **-2.1%** 客数\n:::\n").slides.first.html)
    row = page.at_css(".suada-metrics")
    expect(row["style"]).to match(/\A--suada-values: 3; --suada-fit: [78]\dpx\z/)
    expect(row.css("li > strong").map(&:text)).to eq(["¥4.82 億", "¥0.61 億", "-2.1%"])
    expect(row.at_css("li").text).to eq("¥4.82 億 売上、前年比 +12%")
    sizes = ["$1,234,567,890", "¥4 億 8,200 万円", "We answer within one day"].map do |value|
      compile("# A\n\n::: {use=metric}\n- **#{value}** A\n#{"- **1** B\n" * 3}:::\n").slides.first.html[/--suada-fit: (\d+)px/, 1].to_i
    end
    expect(sizes).to match([be_between(25, 35), 0, 0])
    { "- **1** A" => /two to four/, (["- **1** A"] * 5).join("\n") => /two to four/, "- **1** A\n- B" => /in bold/, "- **1** A\n\n- **2** B" => /blank lines/, "- **1** A\n- **2** B\n\nText" => /only a list/ }.each do |list, help|
      expect { compile("# A\n\n::: {use=metric}\n#{list}\n:::\n") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to match(help) }
    end
  end

  it "gives the dates of a timeline the room of the longest one unless they have the same width" do
    expect(render("timeline", "- **July** Draft\n- **December** Release")["style"]).to match(/\A--suada-date: 5\.\d+em\z/)
    ["- **07:00** Heat\n- **07:05** Brew", "- **July** Draft\n- Release", "- **May** Draft\n- **As soon as the review is done** Release"].each do |list|
      expect(render("timeline", list)["style"]).to be_nil
    end
  end

  it "renders the statement, figure, timeline and transformation as Markdown" do
    expect(render("hero", "## Read **less**\n\nStart here.").at_css("h2 strong").text).to eq("less")
    expect(render("metric", "87%\n\nCache hits").css("p").map(&:text)).to eq(["87%", "Cache hits"])
    expect(render("timeline", "- **2011** Draft\n- **2012** Release").css("strong").map(&:text)).to eq(%w[2011 2012])
    expect(render("transform", "`2 + 3`\n\nSum\n\n`5`").css("code").map(&:text)).to eq(["2 + 3", "5"])
  end

  it "replaces the transform connector when the operation is an explicit arrow" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    require_relative "../support/chrome"

    deck = compile("# Sync\n::: {use=transform}\nLocal\n\n::: {use=arrow variant=left}\n:::\n\nRemote\n:::\n")
    browser = Chrome.start
    browser.content = "<style>#{deck.css}</style>#{deck.slides.first.html}"
    expect(browser.evaluate(<<~JS)).to eq("none")
      getComputedStyle(document.querySelector('.suada-transform > div > .suada-arrow[data-geometry="left"]').parentElement, '::after').content
    JS
  ensure
    browser&.quit
  end

  it "highlights one top-level item by label, motion key or position" do
    list = "- Lexer\n- **Parser**\n- [Generator]{k=emit}"
    expect(render("pipeline active=parser", list).at_css('li[aria-current="step"] strong').text).to eq("Parser")
    expect(render("pipeline active=emit", list).at_css('li[aria-current="step"]').text).to eq("Generator")
    expect(render("steps active=2", "1. Plan\n2. Build").at_css('li[aria-current="step"]').text).to eq("Build")
    expect(render("steps", list).at_css("[aria-current]")).to be_nil
  end

  it "tracks an intermediate result and marks excluded choices without losing inline formatting" do
    chain = render("chain active=middle", "1. A\n2. [B]{k=middle}\n3. C")
    expect(chain.at_css('[aria-current="step"] [data-k="middle"]').text).to eq("B")
    exclusions = render("exclusions", "- **Loops**\n- `goto`")
    expect(exclusions.css("li > del").map(&:text)).to eq(%w[Loops goto])
    expect(exclusions.at_css("del code").text).to eq("goto")
  end

  it "places the takeaway over escaped code" do
    wall = render("code-wall", "~~~html\n<b>text</b>\n~~~\n\n**Render once**")
    expect(wall.at_css("pre").text.strip).to eq("<b>text</b>")
    expect(wall.at_css("pre + p strong").text).to eq("Render once")
  end

  it "selects a layer by label, key or position" do
    %w[service api 2].each do |active|
      layers = render("layers active=#{active}", "- UI\n- [Service]{k=api}\n- Storage")
      expect(layers.css('li[aria-current="step"]').map(&:text)).to eq(["Service"])
    end
  end

  it "turns checklist markers into read-only checkboxes without losing formatting or keys" do
    list = render("checklist", "- [x] [**Test**]{k=test}\n- [ ] Deploy\n- [X] Review")
    boxes = list.css('li input[type="checkbox"][disabled]')
    expect(boxes.map { |box| box.key?("checked") }).to eq([true, false, true])
    expect(boxes.map { |box| box["aria-label"] }).to eq(%w[Test Deploy Review])
    expect(list.at_css('[data-k="test"] strong').text).to eq("Test")
    expect(list.text).not_to match(/\[[xX ]\]/)
  end

  it "pairs highlighted source with literal output" do
    pair = render("code-result", "~~~ruby\nputs '<b>'\n~~~\n\n~~~\n<b>\n~~~")
    expect(pair.css("pre").map { |pre| pre.text.strip }).to eq(["puts '<b>'", "<b>"])
    expect(pair.at_css("pre code span")).not_to be_nil
    expect(pair.at_css("b")).to be_nil
  end

  it "keeps the optional attribution outside the quotation" do
    quote = render("quote", "> Less is more.\n\n**Ada**")
    expect(quote.at_css("blockquote").text.strip).to eq("Less is more.")
    expect(quote.at_css("figcaption strong").text).to eq("Ada")
    expect(render("quote", "> Hello").at_css("figcaption")).to be_nil
  end

  let(:table) { "| Item | Count |\n| --- | --- |\n" }

  it "scales bars to the largest value and handles all-zero series" do
    bars = render("bars", table + "| A | 1.5 |\n| B | 3 |")
    cells = bars.css("tbody td:last-child")
    expect(cells.map(&:text)).to eq(%w[1.5 3])
    expect(cells.first["style"]).to match(/--suada-bar:\s*50(?:\.0+)?%/)
    expect(cells.last["style"]).to match(/--suada-bar:\s*100(?:\.0+)?%/)
    expect(render("bars", table + "| A | 0 |").at_css("td:last-child")["style"]).to match(/--suada-bar:\s*0(?:\.0+)?%/)
  end

  it "draws the columns of a table as lines on an axis with round numbers" do
    line = ->(*rows) { render("line", "| Month | A | B |\n|---|---|---|\n#{rows.map { |row| "| #{row.join(' | ')} |\n" }.join}") }
    chart = line.call(["Jan", 0, 1200], ["Feb", 500, 1500], ["Mar", 1000, 2000])
    ticks = ->(node) { node.css(".suada-y").map(&:text) }
    expect(ticks.call(chart)).to eq(%w[0 500 1,000 1,500 2,000])
    expect(chart.css("g path:first-child").map { |path| path["d"] }).to eq(["M0.0 100.0L50.0 75.0L100.0 50.0", "M0.0 40.0L50.0 25.0L100.0 0.0"])
    expect([chart.css(".suada-x"), chart.css(".suada-end")].map { |nodes| nodes.map(&:text) }).to eq([%w[Jan Feb Mar], %w[A B]])
    expect(chart.at_css(".suada-dots")["d"].scan(/h([\d.]+)/).flatten.map(&:to_f)).to all(be_positive)
    expect([chart.at_css(".suada-line-names"), chart.at_css(".suada-plot")["aria-hidden"], chart.css("table td").size]).to eq([nil, "true", 9])
    expect(line.call(["Jan", 1, 9], ["Feb", 5, 5.1]).css(".suada-line-names span").map(&:text)).to eq(%w[A B])
    days = line.call(*(1..40).map { |n| ["Day #{n}", n, n] })
    expect([36, 24, 14, 7].map { |em| days.css(".suada-x[data-at~='#{em}']").size }).to eq([8, 6, 4, 2])
    { ["Jan", 1, 2] => "two data rows", ["Jan", "1,5", 2] => "decimal values", ["", 1, 2] => "a label" }.each do |row, help|
      rows = help.start_with?("two") ? [row] : [row, ["Feb", 1, 2]]
      expect { line.call(*rows) }.to raise_error(Suada::BuildError, /line/) { |error| expect(error.help).to include(help) }
    end
  end

  it "puts long names above a line chart unless there is room for all their lines beside it" do
    ends = ->(name, value) { render("line", "| Month | #{name} in Japan | #{name} in Europe |\n|---|---|---|\n| Jan | 0 | 20 |\n| Feb | #{value} | 95 |").css(".suada-end").size }
    expect([["Users", 80], ["Monthly active users", 80], ["Monthly active users", 60]].map { |name, value| ends.call(name, value) }).to eq([2, 0, 2])
  end

  it "chooses an axis that encloses negative, distant, equal and nearly equal values" do
    labels = ->(low, high) { Suada::LineChart.scale(low, high).then { |ticks| ticks.map { |tick| Suada::LineChart.label(tick, ticks, "", "") } } }
    expect([labels.call(-1.5, 2.0), labels.call(96.0, 99.0), labels.call(0.0, 0.0), labels.call(0.01, 0.04)])
      .to eq([%w[−2 −1 0 1 2], %w[96 97 98 99], %w[0.0 0.5 1.0], %w[0.00 0.01 0.02 0.03 0.04]])
    expect([labels.call(5.0, 5.0), labels.call(-5.0, -5.0), labels.call(966388181572.0884, 966388181572.0885)].map { |ticks| [ticks.first, ticks.last] })
      .to eq([%w[0 6], %w[−6 0], %w[0 1,000,000,000,000]])
  end

  it "draws a bar for each number of a row and scales all of them to the largest one" do
    bars = render("bars", "| Shop | 2025 | 2026 |\n|---|---|---|\n| A | 5 | 10 |\n| B | 0 | 20 |").at_css("table")
    expect([bars["class"], bars["style"]]).to eq(["suada-groups", "--suada-series: 2"])
    expect(bars.css("tbody tr").map { |row| row.css("td").map { |cell| cell["style"].to_s[/[\d.]+(?=%)/]&.to_f } }).to eq([[nil, 25.0, 50.0], [nil, 0.0, 100.0]])
    expect(render("bars", table + "| A | 1 |").at_css("table")["class"]).to be_nil
    wide = "| #{%w[Shop A B C D E].join(' | ')} |\n|#{'---|' * 6}\n| X#{' | 1' * 5} |"
    expect { render("bars", wide) }.to raise_error(Suada::BuildError) { |error| expect(error.help).to include("use 2 to 5 columns") }
    expect { render("sequence", "| A | B |\n| --- | --- |\n| 1 | 2 |") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to eq("use 3 columns: from, to and message") }
    expect { render("breakdown", wide) }.to raise_error(Suada::BuildError) { |error| expect(error.help).to eq("use 2 columns: label and number") }
  end

  it "stacks the numbers of a row and adds them up" do
    rows = "| Shop | Hot | Iced |\n|---|---|---|\n| A | $1,200.5 | $400 |\n| B | $0 | $800 |"
    chart = render("bars variant=stacked active=2", rows)
    bars = chart.css(".suada-stacks > div")
    expect(bars.map { |bar| bar.css("[data-series]").map { |part| [part["data-series"], part["style"][/[\d.]+/].to_f, part.text] } }).to eq([[["1", 75.008, "1,200.5"], ["2", 24.992, "400"]], [["2", 49.984, "800"]]])
    expect([chart.css(".suada-total").map(&:text), chart.css("p span").map(&:text), bars.map { |bar| bar["aria-current"] }]).to eq([["$1,600.5", "$800.0"], %w[Hot Iced], [nil, "step"]])
    expect([chart.at_css(".suada-stacks")["aria-hidden"], chart.css(".suada-stacks + table td").size]).to eq(["true", 6])
    share = render("bars variant=stacked", "| A | B | C |\n|---|---|---|\n| x | 30% | 70% |\n| y | 0% | 0% |")
    expect([share.css("[data-room]").map(&:text), share.css(".suada-total").size]).to eq([%w[30% 70%], 0])
    { "bars variant=up" => "use variant=stacked", "line variant=stacked" => "remove variant", "bars variant=stacked" => "add another column" }.each do |name, help|
      expect { render(name, "| A | B |\n|---|---|\n| x | 1 |\n| y | 2 |") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to include(help) }
    end
  end

  it "leaves a gap in a line for each empty cell" do
    chart = render("line", "| M | A | B |\n|---|---|---|\n| 1 | 0 | 10 |\n| 2 | 5 | |\n| 3 | | 10 |\n| 4 | | 10 |\n| 5 | 10 | |")
    expect(chart.css("g path:first-child").map { |path| path["d"] }).to eq(["M0.0 100.0L25.0 50.0M100.0 0.0", "M0.0 0.0M50.0 0.0L75.0 0.0"])
    expect([chart.css(".suada-dots").map { |path| path["d"].count("M") }, chart.css(".suada-line-names span").size, chart.css(".suada-end").size]).to eq([[3, 3], 2, 0])
    long = (1..14).map { |n| "| #{n} | #{n unless [3, 5].include?(n)} |\n" }.join
    expect(render("line", table + long).at_css(".suada-dots")["d"].count("M")).to eq(2)
    expect { render("line", "| M | A | B |\n|---|---|---|\n| 1 | 0 | |\n| 2 | 5 | |") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to eq("give each line at least one number") }
  end

  it "reads numbers with thousands separators and keeps them as written" do
    cells = render("bars", table + "| A | 1,200 |\n| B | 2,400.0 |").css("tbody td:last-child")
    expect([cells.map(&:text), cells.first["style"]]).to match([["1,200", "2,400.0"], /--suada-bar:\s*50(?:\.0+)?%/])
    expect(render("breakdown", table + "| A | 1,000 |\n| B | 3,000 |").css("i").map { |part| part["data-share"].to_f }).to eq([25.0, 75.0])
    expect(render("line", table + "| A | -1,000 |\n| B | 1,000 |").css(".suada-y").map(&:text)).to eq(["−1,000", "−500", "0", "500", "1,000"])
    ["1,5", "12,00", "1,2345", "0,123", ",100", "1,,000"].product(%w[bars line]) do |value, name|
      expect { render(name, table + "| A | #{value} |\n| B | 1 |") }.to raise_error(Suada::BuildError)
    end
  end

  it "reads a unit that all numbers share and repeats it on the axis" do
    bars = render("bars", table + "| A | $1,200 |\n| B | $2,400 |").css("tbody td:last-child")
    expect([bars.map(&:text), bars.first["style"]]).to match([["$1,200", "$2,400"], /--suada-bar:\s*50(?:\.0+)?%/])
    expect(render("breakdown", table + "| A | 25% |\n| B | 75% |").css("i").map { |part| part["data-share"].to_f }).to eq([25.0, 75.0])
    axis = ["-¥1,000", "−¥1,000", "¥-1,000"].map { |low| render("line", table + "| A | #{low} |\n| B | ¥1,000 |").css(".suada-y").map(&:text) }
    expect(axis).to all(eq(["−¥1,000", "−¥500", "¥0", "¥500", "¥1,000"]))
    { %w[1,200円 2,400円] => "円", ["1.2 ms", "2.4 ms"] => " ms", %w[$1.2M $2.4M] => "M", %w[5km/h 10km/h] => "km/h" }.each do |(low, high), unit|
      rows = table + "| A | #{low} |\n| B | #{high} |"
      expect(render("bars", rows).at_css("tbody td:last-child")["style"]).to match(/--suada-bar:\s*50(?:\.0+)?%/)
      expect(render("line", rows).css(".suada-y").map(&:text)).to all(end_with(unit))
    end
    [%w[30% 40], %w[$1 €2], %w[% 3%], %w[¥¥1 ¥¥2], %w[3px 4em], %w[1.2万円 3億円], %w[5分30秒 6分10秒], %w[1e3 2e3], %w[12/20 13/20]].product(%w[bars line]) do |(first, second), name|
      expect { render(name, table + "| A | #{first} |\n| B | #{second} |") }.to raise_error(Suada::BuildError)
    end
  end

  it "counts matrix rows from one, excluding the header" do
    body = table + "| A | 1 |\n| B | 2 |"
    expect(render("matrix active=2", body).at_css('tbody tr[aria-current="step"] td').text).to eq("B")
    expect(render("matrix", body).at_css("[aria-current]")).to be_nil
  end

  it "rejects malformed chart data and missing matrix rows" do
    [table, table + "| | 4 |", table + "| A | 3-4 |", "| A | B | C |\n|---|---|---|\n| a | 1 | |"].each do |body|
      expect { render("bars", body) }.to raise_error(Suada::BuildError, /bars/) do |err|
        expect(err.kind).to eq(:accepts)
      end
    end
    expect { render("matrix", table) }.to raise_error(Suada::BuildError, /matrix/)
    expect { render("bars active=2", table + "| A | 1 |") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to eq("select a data row from 1 through 1") }
  end

  it "highlights one line and its name, at the end or above the chart" do
    { "| 1 | 9 |" => ".suada-end", "| 5 | 5 |" => ".suada-line-names > span" }.each do |last, names|
      chart = render("line active=2", "| M | A | B |\n|---|---|---|\n| x | 1 | 2 |\n| y #{last}")
      expect(["g", names, "thead th"].map { |selector| chart.css(selector).map { |node| node["aria-current"] } }).to eq([[nil, "step"], [nil, "step"], [nil, nil, "step"]])
    end
    expect_invalid("line active=2", table + "| A | 1 |\n| B | 2 |")
    expect_invalid("line active=A", table + "| A | 1 |\n| B | 2 |")
  end

  it "highlights one item of a breakdown in the strip and in the legend" do
    parts = render("breakdown active=2", table + "| A | 1 |\n| B | 3 |")
    expect(["i", "tbody tr"].map { |selector| parts.css(selector).map { |node| node["aria-current"] } }).to eq([[nil, "step"], [nil, "step"]])
  end

  it "highlights one bar" do
    rows = render("bars active=2", table + "| A | 1 |\n| B | 2 |").css("tbody tr")
    expect(rows.map { |row| row["aria-current"] }).to eq([nil, "step"])
  end

  def expect_invalid(name, *bodies)
    bodies.each do |body|
      expect { render(name, body) }.to raise_error(Suada::BuildError, /#{name.split.first}/) do |err|
        expect([err.line, err.kind]).to eq([2, :accepts])
      end
    end
  end

  it "marks a branch by label, key or position below the question" do
    %w[retry again 2].each do |active|
      branch = render("branch active=#{active}", "**Ready?**\n\n- Ship\n- [Retry]{k=again}")
      expect(branch.at_css("p strong").text).to eq("Ready?")
      expect(branch.css('li[aria-current="step"]').map(&:text)).to eq(["Retry"])
    end
  end

  it "turns shortcut keys into kbd elements and preserves code in descriptions" do
    shortcuts = render("shortcuts", table + "| `Ctrl` + `K` | Open `menu` |\n| `Esc` | Close |")
    expect(shortcuts.css("td:first-child kbd").map(&:text)).to eq(%w[Ctrl K Esc])
    expect(shortcuts.at_css("td:last-child code").text).to eq("menu")
  end

  it "selects a part by row number and preserves its formatted meaning" do
    anatomy = render("anatomy active=2", table + "| Path | File |\n| Query | **Filters** |")
    expect(anatomy.at_css('tbody tr[aria-current="step"] strong').text).to eq("Filters")
  end

  it "rejects incomplete branches, missing keys and malformed part tables" do
    wide = "| A | B | C |\n|---|---|---|\n| `a` | b | c |\n| `d` | e | f |"
    expect_invalid("branch", "- A\n- B", "Pick\n\n- A", "Pick\n\n- A\n  - B\n- C", "Pick\n\n- A\n- ")
    expect_invalid("branch active=a", "Pick\n\n- A\n- A")
    expect_invalid("shortcuts", table, wide, table + "| `a` | First |\n| b | Second |")
    expect_invalid("shortcuts active=1", table + "| `a` | First |")
    expect_invalid("anatomy", table, wide, table + "| A | One |", table + "| A | One |\n| | Two |", table + "| A | One |\n| B | |")
    expect_invalid("anatomy active=A", table + "| A | One |\n| B | Two |")
  end

  let(:triples) { "| From | To | Message |\n| --- | --- | --- |\n" }

  it "places message arrows between the participants in order of appearance" do
    sequence = render("sequence", triples + "| A | B | Start |\n| B | &lt;C&gt; | Send |\n| &lt;C&gt; | A | End |")
    expect(sequence.css(".suada-actors span").map(&:text)).to eq(%w[A B <C>])
    rows = sequence.css("tbody tr")
    expect(rows.map { |r| r["data-direction"] }).to eq(%w[right right left])
    expect(rows.last["style"]).to include("--suada-start: 1", "--suada-span: 3")
  end

  it "places a message to its own sender next to the line of the sender" do
    sequence = render("sequence", triples + "| A | A | Check |\n| A | B | Send |\n| B | B | Store |")
    rows = sequence.css("tbody tr")
    expect(rows.map { |row| [row["data-self"], row["data-direction"], row["style"]] }).to eq([["", "right", "--suada-start: 1; --suada-span: 2"], [nil, "right", "--suada-start: 1; --suada-span: 2"], ["", "left", "--suada-start: 1; --suada-span: 2"]])
    expect { render("sequence", triples + "| A | A | Check |") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to eq("include at least two participants") }
  end

  it "draws the arrow of a reply as a dashed line" do
    table = "| From | To | Message | Line |\n| --- | --- | --- | --- |\n| A | B | Send | |\n| B | A | Done | %s |"
    sequence = render("sequence active=2", format(table, "reply"))
    expect(sequence.css("tbody tr").map { |row| [row["data-reply"], row.css("td").map(&:text), row["aria-current"]] }).to eq([[nil, %w[A B Send], nil], ["", %w[B A Done], "step"]])
    expect(sequence.css("thead th").map(&:text)).to eq(%w[From To Message])
    expect { render("sequence", format(table, "dotted")) }.to raise_error(Suada::BuildError) { |error| expect(error.help).to start_with("write reply in the fourth column") }
  end

  it "limits the text of a sequence only when its messages do not fit" do
    sizes = [1, 3].map do |count|
      sequence = render("sequence", triples + ("| A | B | A message |\n| B | C | An answer that needs two lines on a slide |\n" * count))
      sequence.css(".suada-actors, table").map { |node| node["style"].to_s[/min\(1em, (\d+)px\)/, 1]&.to_i }.uniq
    end
    expect(sizes).to match([[nil], [be_between(20, 31)]])
  end

  it "marks a message by row number and keeps inline markup" do
    sequence = render("sequence active=2", triples + "| App | API | Request |\n| API | App | `200` **OK** |")
    row = sequence.at_css('tbody tr[aria-current="step"]')
    expect(row.at_css("code").text).to eq("200")
    expect(row.at_css("strong").text).to eq("OK")
  end

  it "reads a unit that all times of a waterfall share" do
    rows = [["| A | 0分 | 30分 |\n| B | 30分 | 1,470分 |"], ["| A | 0 | 30 |\n| B | 30 | 1470 |"]].map { |(body)| render("waterfall", triples + body).css("tbody tr").map { |row| row["style"] } }
    expect(rows.first).to eq(rows.last)
    expect { render("waterfall", triples + "| A | 0 | 30分 |") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to eq("give all numbers the same unit, unlike '0' and '30分'") }
  end

  it "reads full-width numbers and names the cell that is not a number" do
    bars = ["| A | １，２００円 |\n| B | ６００円 |", "| A | 1,200円 |\n| B | 600円 |"].map { |body| render("bars", table + body).css("tbody td[style]").map { |cell| cell["style"] } }
    expect(bars.first).to eq(bars.last)
    lines = ["| A | －５ |\n| B | ＋３ |", "| A | -5 |\n| B | 3 |"].map { |body| render("line", table + body).css("path").map { |path| path["d"] } }
    expect(lines.first).to eq(lines.last)
    { "▲5" => /instead of '▲5'\z/, "約5" => /\Ause decimal values.*instead of '約5'\z/, "--5" => /instead of '--5'\z/ }.each do |cell, help|
      expect { render("bars", table + "| A | 3 |\n| B | #{cell} |") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to match(help) }
    end
    expect { render("line", table + "| A | 3 |\n| B | ▲5 |") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to end_with("instead of '▲5'") }
  end

  it "draws bars for negative numbers to the left of zero" do
    rows = "| A | +30円 |\n| B | －10円 |\n| C | 0円 |"
    signed = render("bars active=2", table + rows).at_css("table")
    expect([signed["class"], signed["style"]]).to eq(["suada-signed", "--suada-zero: 25.0%"])
    expect(signed.css("tbody td:last-child").map { |cell| [cell.text, cell["style"]] }).to eq(
      [["+30円", "--suada-bar: 75.0%; --suada-from: 25.0%"], ["－10円", "--suada-bar: 25.0%; --suada-from: 0.0%"], ["0円", "--suada-bar: 0.0%; --suada-from: 25.0%"]]
    )
    losses = render("bars", "| Shop | 2025 | 2026 |\n|---|---|---|\n| A | -5 | -1,000 |").at_css("table")
    expect([losses["class"], losses["style"]]).to eq(["suada-groups suada-signed", "--suada-series: 2; --suada-zero: 100.0%"])
    expect { render("bars variant=stacked", "| Shop | 2025 | 2026 |\n|---|---|---|\n| A | 5 | -1 |") }
      .to raise_error(Suada::BuildError) { |error| expect(error.help).to eq("remove variant=stacked to show negative numbers such as -1") }
  end

  it "scales waterfall rows to the latest end time" do
    waterfall = render("waterfall active=2", triples + "| Parse | 0 | 1.5 |\n| Build | 1 | 3 |")
    row = waterfall.at_css('tbody tr[aria-current="step"]')
    expect(row["style"]).to match(/--suada-start:\s*25(?:\.0+)?%/)
    expect(row["style"]).to match(/--suada-width:\s*75(?:\.0+)?%/)
  end

  it "scales breakdown shares to the total and keeps the raw values" do
    breakdown = render("breakdown", table + "| A | 1 |\n| B | 3 |")
    expect(breakdown.css("[data-share]").map { |segment| Float(segment["data-share"]) }).to eq([25, 75])
    expect(breakdown.css("tbody td:last-child").map(&:text)).to eq(%w[1 3])
  end

  it "rejects invalid endpoints, timings and breakdown totals" do
    large = "1#{'0' * 308}"
    expect_invalid("waterfall", triples + "| A | #{large} | #{large} |")
    expect_invalid("breakdown", table + "| A | #{large} |\n| B | #{large} |")
    pair = table + "| A | 1 |"
    expect_invalid("sequence", triples, pair, triples + "| A | A | Loop |", triples + "| | B | Start |",
                   triples + "| A | | Stop |", triples + "| A | B | |")
    expect_invalid("sequence active=2", triples + "| A | B | Start |")
    expect_invalid("waterfall", triples, pair, triples + "| | 0 | 1 |", triples + "| A | -1 | 2 |",
                   triples + "| A | 0 | 0 |", triples + "| A | 1 | 2ms |")
    expect_invalid("waterfall active=A", triples + "| A | 1 | 2 |")
    expect_invalid("breakdown", table, triples + "| A | 1 | 2 |", table + "| | 1 |", table + "| A | 0 |",
                   table + "| A | -1 |\n| B | 2 |", table + "| A | 2-3 |")
    expect_invalid("breakdown active=2", pair)
  end

  it "supports an optional QR image alongside a reference list" do
    deck = compile(<<~MARKDOWN)
      ---
      plugins: qr
      ---
      # Read more
      ::: {use=references}
      - [Docs](https://example.com/)

      ~~~qr {alt="Open the docs"}
      https://example.com/
      ~~~
      :::
    MARKDOWN
    root = Nokogiri::HTML5.fragment(deck.slides.first.html).at_css(".suada-references")
    expect(root.at_css("a")["href"]).to eq("https://example.com/")
    expect(deck.assets).to have_key(root.at_css('img[alt="Open the docs"]')["src"])
  end

  describe "flowchart" do
    def chart(arrows, options = "")
      render("flowchart #{options}".strip, "| From | To | Label |\n|---|---|---|\n#{arrows.map { |row| "| #{[*row, nil].take(3).join(' | ')} |\n" }.join}")
    end

    it "fits the column that it stands in" do
      chart = "::: {use=flowchart}\n| From | To | Label |\n|---|---|---|\n| Order | Pay | |\n| Pay | Brew | accepted |\n| Brew | Counter | for here |\n:::"
      slide = lambda do |settings, slots|
        compile("<!-- {\"layout\":\"columns\"#{settings}} -->\n# A\n\n#{slots.map { |name| "::: {slot=#{name}}\n#{chart}\n:::\n" }.join("\n")}")
      end
      charts = ->(deck) { Nokogiri::HTML5.fragment(deck.slides.first.html).css(".suada-flow") }
      width = ->(part) { part["style"][/--suada-width: ([\d.]+)em/, 1].to_f * part["style"][/min\(([\d.]+)em/, 1].to_f }
      expect(charts.call(compile("# A\n\n#{chart}\n")).map { |part| part["data-direction"] }).to eq(%w[right])
      halves, thirds, uneven = [["", %w[left right]], ["", %w[left middle right]], [%(,"widths":"3:1"), %w[left right]]].map { |settings, slots| charts.call(slide.call(settings, slots)) }
      expect(halves.map { |part| part["data-direction"] }).to eq(%w[down down])
      expect(halves.map(&width)).to all(be <= 17.8)
      expect(thirds.map(&width)).to all(be <= 11.4)
      # The same chart twice, in columns of different widths.
      expect(width.call(uneven.first)).to be > width.call(uneven.last)
    end

    def spots(part)
      part.css(".suada-box").to_h { |box| [box.text, box["style"].scan(/[\d.]+/).map(&:to_f)] }
    end

    it "places each box behind the ones that lead to it and draws one arrow for each row" do
      part = chart([%w[A B], ["B", "**C**", "`yes`"], %w[B D], %w[A D]])
      left = spots(part).transform_values(&:first)
      expect(left["A"]).to be < left["B"]
      expect(left["B"]).to be < left["C"]
      expect(left["C"]).to eq(left["D"])
      expect([part.css(".suada-arrows path").size, part.css(".suada-tip").size]).to eq([4, 4])
      expect(part.at_css(".suada-label").inner_html).to eq("<code>yes</code>")
      expect([part.at_css(".suada-flow")["aria-hidden"], part.css("table tbody tr").size]).to eq(["true", 4])
    end

    it "points an arrow that closes a loop backwards" do
      part = chart([%w[A B go], %w[B C], %w[C A again], %w[B A back]])
      expect(part.css(".suada-tip").map { |tip| tip["data-back"] }).to eq(%w[false false true true])
      expect(part.css(".suada-label[data-side]").map(&:text)).to eq(%w[go back])
    end

    it "keeps boxes apart and inside the chart for any connections" do
      random = Random.new(1)
      40.times do
        names = ("A".."Z").first(random.rand(2..26))
        arrows = Array.new(random.rand(1..40)) { names.sample(2, random:) }.uniq
        part = chart(arrows, ["", "variant=down", "variant=right"].sample(random:))
        width, height = part.at_css(".suada-flow")["style"].scan(/(?:box|row): ([\d.]+)%/).flatten.map(&:to_f)
        boxes = spots(part).values
        expect(boxes).to all(satisfy { |x, y| x.between?(-0.1, 100.1 - width) && y.between?(-0.1, 100.1 - height) })
        expect(boxes.combination(2)).to(be_none { |(a, b), (c, d)| (a - c).abs < width - 0.1 && (b - d).abs < height - 0.1 })
      end
    end

    it "runs down when the boxes do not fit beside each other, and as variant says" do
      direction = ->(part) { part.at_css(".suada-flow")["data-direction"] }
      chain = ("A".."J").map { |name| "Stage #{name}" }.each_cons(2).to_a
      expect([direction.call(chart(chain.take(3))), direction.call(chart(chain)), direction.call(chart(chain.take(3), "variant=down"))]).to eq(%w[right down down])
    end

    it "limits the text in pixels, so that a chart fits a theme with larger text" do
      limit = ->(rows) { chart(rows).at_css(".suada-flow")["style"][/size: min\((.+?)em, (.+?)px/] && [$1.to_f, $2.to_f] }
      short, long = limit.call([%w[A B]]), limit.call(("A".."G").each_cons(2).to_a)
      expect(short.last).to be >= 44
      expect(long.last).to be_between(long.first * 32, 40)
    end

    it "highlights a box by its label or number and keeps motion keys only in the boxes" do
      rows = [["[Order]{k=order}", "Pay"], ["Pay", "Ship"]]
      expect(%w[pay 2].map { |active| chart(rows, "active=#{active}").at_css("[aria-current]").text }).to eq(%w[Pay Pay])
      expect(chart(rows).css('[data-k="order"]').size).to eq(1)
    end

    it "keeps room for the longest word when the text shrinks in a narrow place" do
      rows = [["Order", "Pay"], ["Pay", "Brew", "accepted"], ["Brew", "Counter", "for here"], ["Brew", "Rider", "to go"]]
      [rows, rows.map { |row| row.take(2) }, rows.take(2)].each do |list|
        style = chart(list, "variant=right").at_css(".suada-flow")["style"]
        box, limit = style[/--suada-box: ([\d.]+)%/, 1].to_f, style[/([\d.]+)cqi/, 1].to_f
        longest = list.flat_map { |row| row.take(2) }.map { |name| Suada::LineChart.width(name) }.max
        expect(box / limit).to be >= longest + 1.35
      end
    end

    it "widens only the gaps that hold a label" do
      lefts = ->(rows) { chart(rows, "variant=right").css(".suada-box").map { |box| box["style"][/left: ([\d.]+)/, 1].to_f }.each_cons(2).map { |one, two| two - one } }
      first, second, third = lefts.call([["A", "B"], ["B", "C", "requests"], ["C", "D"]])
      expect(second).to be > first + 5
      expect(third).to be_within(0.1).of(first)
      expect(lefts.call([%w[A B], %w[B C], %w[C D]]).uniq { |gap| gap.round(1) }.size).to eq(1)
    end

    it "moves the labels of crossing arrows apart, each to the side of the box that its arrow leaves" do
      { "right" => "top", "down" => "left" }.each do |variant, side|
        html = chart([%w[A C AC], %w[B D BD], %w[A D AD], %w[B C BC]], "variant=#{variant}")
        labels, boxes = %w[.suada-label .suada-box].map { |selector| html.css(selector).to_h { |node| [node.text, node["style"][/#{side}: ([\d.]+)/, 1].to_f] } }
        order = labels.sort_by(&:last)
        expect(order.each_cons(2).map { |one, two| two.last - one.last }.min).to be > 5
        expect(order[1..2].map { |name, _| boxes[name[0]] }).to eq(boxes.values_at("A", "B").sort)
      end
      expect(chart([["A", "B", "<br>"]]).css(".suada-label").size).to eq(1)
    end

    it "draws an arrow from a box to itself in its own room next to the box" do
      rows = [%w[A B], %w[A C], %w[A D], %w[B B again], ["C", "C", ""]]
      { "right" => %w[top row], "down" => %w[left box] }.each do |variant, (side, size)|
        html = chart(rows, "variant=#{variant}")
        depth = html.at_css(".suada-flow")["style"][/--suada-#{size}: ([\d.]+)%/, 1].to_f
        at = ->(node) { node["style"][/#{side}: ([\d.]+)/, 1].to_f }
        places = html.css(".suada-box").to_h { |box| [box.text, at.call(box)] }
        label, box = at.call(html.at_css(".suada-label")), places.fetch("B")
        others = places.except("A", "B").values
        expect(html.css(".suada-tip[data-loop]").size).to eq(2)
        expect(variant == "right" ? label < box : label > box + depth).to be(true)
        expect(others.none? { |other| other < label && label < other + depth }).to be(true)
      end
      expect(chart([%w[A A]]).css(".suada-box").size).to eq(1)
    end

    it "draws frames that contain the boxes of their group and no other box" do
      random = Random.new(1)
      40.times do |turn|
        pairs = Array.new(12) { [random.rand(10), random.rand(10)] }.reject { |from, to| from == to }.uniq
        boxes = pairs.flatten.uniq.shuffle(random:)
        groups = [boxes.shift(3), boxes.shift(2)]
        list = groups.each_with_index.map { |items, index| "- Group #{index}\n#{items.map { |item| "  - Box #{item}\n" }.join}" }.join
        html = render("flowchart#{" variant=#{%w[right down][turn % 2]}"}", "| A | B |\n|---|---|\n#{pairs.map { |from, to| "| Box #{from} | Box #{to} |\n" }.join}\n#{list}")
        size = html.at_css(".suada-flow")["style"].scan(/--suada-(?:box|row): ([\d.]+)%/).flatten.map(&:to_f)
        numbers = ->(node) { node["style"].scan(/([\d.]+)%/).flatten.map(&:to_f) }
        places = html.css(".suada-box").to_h { |box| [box.text, numbers.call(box) + size] }
        frames = html.css(".suada-group").map(&numbers)
        apart = ->(one, two) { [0, 1].any? { |side| one[side] + one[side + 2] <= two[side] + 0.05 || two[side] + two[side + 2] <= one[side] + 0.05 } }
        expect(apart.call(*frames) && places.values.combination(2).all? { |one, two| apart.call(one, two) }).to be(true)
        frames.zip(groups).each do |frame, items|
          inside, outside = places.partition { |label, _| items.include?(label[/\d+/].to_i) }
          expect(outside.all? { |_, box| apart.call(frame, box) }).to be(true)
          expect(inside.all? { |_, box| [0, 1].all? { |side| box[side] >= frame[side] - 0.05 && box[side] + box[side + 2] <= frame[side] + frame[side + 2] + 0.05 } }).to be(true)
        end
      end
    end

    it "makes a frame as wide as its title" do
      title = "Managed by the platform team"
      { "right" => ["B"], "down" => ["B"], nil => %w[B C] }.each do |variant, boxes|
        list = "- #{title}\n#{boxes.map { |box| "  - #{box}\n" }.join}"
        html = render("flowchart#{" variant=#{variant}" if variant}", "| X | Y |\n|---|---|\n| A | B |\n| B | C |\n\n#{list}")
        flow = html.at_css(".suada-flow")["style"]
        width = html.at_css(".suada-group")["style"][/width: ([\d.]+)%/, 1].to_f * flow[/--suada-width: ([\d.]+)em/, 1].to_f / 100
        expect(width).to be >= Suada::LineChart.width(title) * flow[/--suada-small: ([\d.]+)em/, 1].to_f
      end
    end

    it "breaks a title that is longer than its frame and keeps room for its lines" do
      rows = %w[A B C D E F G H].each_cons(2).map { |from, to| "| #{from} | #{to} |\n" }.join
      room = lambda do |variant, title|
        html = render("flowchart variant=#{variant}", "| X | Y |\n|---|---|\n#{rows}\n- #{title}\n  - B")
        flow, name = %w[.suada-flow .suada-group-title].map { |selector| html.at_css(selector)["style"] }
        box = html.css(".suada-box").find { |node| node.text == "B" }["style"]
        gap = box[/top: ([\d.]+)/, 1].to_f - name[/top: ([\d.]+)/, 1].to_f
        [name[/white-space: normal/], gap * flow[/--suada-height: ([\d.]+)em/, 1].to_f / 100, flow[/--suada-small: ([\d.]+)em/, 1].to_f]
      end
      expect(%w[right down].map { |variant| room.call(variant, "Short").first }).to eq([nil, nil])
      wrapped, height, small = room.call("right", "Runs in the data center of the customer")
      expect(wrapped).to eq("white-space: normal")
      expect(height).to be > small * 1.2 * 3
      expect(Suada::Flowchart::Groups.wrap("決済サービスの担当", 5.0)).to eq(3)
      expect(Suada::Flowchart::Groups.wrap("Managed by us", 7.0)).to eq(2)
    end

    it "leaves the container of the slide in the viewer without a style" do
      names = File.read("lib/suada/assets/viewer.js").scan(/className = "([^"]+)"/).flatten
      expect(names).to include("suada-frame")
      expect(Dir["lib/suada/styles/*.css"].select { |file| File.read(file).match?(/\.(?:#{names.join("|")})(?![\w-])/) }).to eq([])
    end

    it "explains lists that name no groups of boxes" do
      { "- G\n  - C" => "unlike 'C'", "- G\n  - A\n- H\n  - A" => "put 'A' in one group", "- A" => "nested list", "Text" => "optional list of groups" }.each do |list, help|
        expect { render("flowchart", "| A | B |\n|---|---|\n| A | B |\n\n#{list}") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to include(help) }
      end
      expect(render("flowchart", "| A | B |\n|---|---|\n| A | B |\n\n- **G** x\n  - A").at_css(".suada-group-title").inner_html).to eq("<strong>G</strong> x")
    end

    it "explains rows that it cannot draw" do
      { [%w[A A], %w[A A]] => /remove row 2, .* in row 1/, [%w[A B], %w[B C], %w[A B]] => /remove row 3, .* in row 1/, [%w[A B], ["A", ""]] => /both ends .* row 2/,
        (1..31).each_cons(2).to_a => /at most 30/ }.each do |rows, help|
        expect { chart(rows) }.to raise_error(Suada::BuildError) { |error| expect(error.help).to match(help) }
      end
      expect { chart([%w[A B]], "active=C") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to match(/active .* 1 through 2 .* A, B/) }
      expect { chart([%w[A B]], "variant=up") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to match(/variant=down/) }
      expect { chart([%w[A B]], "style=bold") }.to raise_error(Suada::BuildError, /flowchart, tree, traversal accept variant/) { |error| expect(error.help).to eq("remove style from 'flowchart'") }
    end
  end

  it "reports invalid shapes and missing or ambiguous active items at the opening fence" do
    {
      "compare" => "## Only one\n\ntext",
      "chain active=4" => "- A\n- B",
      "exclusions" => "no list",
      "code-wall" => "only a caption",
      "code-result" => "~~~\nonly source\n~~~",
      "layers" => "- a\n  - b",
      "checklist" => "- [x] Done\n- Missing marker",
      "checklist active=1" => "- [ ] Open",
      "quote" => "no quotation",
      "metric active=1" => "42",
      "matrix" => "| Name |\n| --- |\n| A |",
      "matrix active=2" => table + "| A | 1 |",
      "metric" => "",
      "hero" => "",
      "transform" => "input\n\noutput",
      "references" => "no list",
      "timeline" => "no list",
      "steps active=0" => "- One",
      "steps active=1" => "no list",
      "pipeline active=missing" => "- One",
      "pipeline active=one" => "- One\n- One"
    }.each do |name, body|
      expect { render(name, body) }.to raise_error(Suada::BuildError, /#{name.split.first}/) do |err|
        expect([err.line, err.slide_key]).to eq([2, "example"])
      end
    end
  end
end
