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

  it "renders the statement, figure, timeline and transformation as Markdown" do
    expect(render("hero", "## Read **less**\n\nStart here.").at_css("h2 strong").text).to eq("less")
    expect(render("metric", "87%\n\nCache hits").css("p").map(&:text)).to eq(["87%", "Cache hits"])
    expect(render("timeline", "- **2011** Draft\n- **2012** Release").css("strong").map(&:text)).to eq(%w[2011 2012])
    expect(render("transform", "`2 + 3`\n\nSum\n\n`5`").css("code").map(&:text)).to eq(["2 + 3", "5"])
  end

  it "replaces the transform connector when the operation is an explicit arrow" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    require "ferrum"

    deck = compile("# Sync\n::: {use=transform}\nLocal\n\n::: {use=arrow variant=left}\n:::\n\nRemote\n:::\n")
    browser = Ferrum::Browser.new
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

  it "counts matrix rows from one, excluding the header" do
    body = table + "| A | 1 |\n| B | 2 |"
    expect(render("matrix active=2", body).at_css('tbody tr[aria-current="step"] td').text).to eq("B")
    expect(render("matrix", body).at_css("[aria-current]")).to be_nil
  end

  it "rejects malformed chart data and missing matrix rows" do
    [table, table + "| | 4 |", table + "| A | -2 |", table + "| A | 3px |", "| A | B | C |\n|---|---|---|\n| a | 1 | 2 |"].each do |body|
      expect { render("bars", body) }.to raise_error(Suada::BuildError, /bars/) do |err|
        expect(err.kind).to eq(:accepts)
      end
    end
    expect { render("matrix", table) }.to raise_error(Suada::BuildError, /matrix/)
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
      "bars active=1" => table + "| A | 1 |",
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
