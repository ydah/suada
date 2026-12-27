# frozen_string_literal: true

require_relative "../support/chrome"
require "timeout"
require "tmpdir"
require "suada"

RSpec.describe "interactive slide components" do
  around do |example|
    Dir.mktmpdir do |dir|
      @source = File.join(dir, "deck.md")
      example.run
    end
  end

  def compile(body)
    File.write(@source, "# Demo\n#{body}\n")
    Suada.compile(@source)
  end

  let(:deck) do
    compile(<<~MARKDOWN)
      ::: {use=countdown}
      00:03
      :::

      ::: {use=reveal}
      Two plus two?

      [**Four**]{k=answer}
      :::

      ::: {use=picker}
      - **Tea**
      - Coffee
      :::

      ---

      # Break
    MARKDOWN
  end

  it "prints the starting time, answer and options without live controls" do
    page = Nokogiri::HTML5.fragment(deck.slides.first.html)
    expect(page.at_css(".suada-countdown button[disabled]").text).to eq("00:03")
    expect(page.css(".suada-reveal p:not([hidden])").map(&:text)).to eq(["Two plus two?", "Four"])
    expect(page.at_css('.suada-reveal [data-k="answer"] strong').text).to eq("Four")
    expect(page.css(".suada-picker li").map(&:text)).to eq(%w[Tea Coffee])
    expect(page.at_css(".suada-picker li strong").text).to eq("Tea")
    expect(page.css(".suada-reveal button[hidden], .suada-picker button[hidden]").size).to eq(2)
  end

  it "accepts both duration limits" do
    %w[00:01 99:59].each do |duration|
      slide = compile("::: {use=countdown}\n#{duration}\n:::").slides.first
      expect(Nokogiri::HTML5.fragment(slide.html).at_css(".suada-countdown button").text).to eq(duration)
    end
  end

  it "rejects invalid content and active selections on the opening line" do
    {
      "countdown" => ["00:00", "00:60", "1:00", "100:00", "**00:03**", "00:03\n\nMore"],
      "reveal" => ["Question?", "Question?\n\nAnswer\n\nMore"],
      "picker" => ["- One", "- One\n  - Nested\n- Two"],
      "countdown active=1" => ["00:03"], "reveal active=1" => ["Q\n\nA"], "picker active=1" => ["- A\n- B"]
    }.each do |options, bodies|
      bodies.each do |body|
        expect { compile("::: {use=#{options}}\n#{body}\n:::") }.to raise_error(Suada::BuildError) do |error|
          expect([error.line, error.kind]).to eq([2, :accepts])
        end
      end
    end
  end

  it "runs independently in a single file and resets on returning to the slide" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    html = "#{@source}.html"
    Suada::Emitter::Static.single_file(deck, html)
    page = Chrome.start
    page.go_to("file://#{html}")
    Timeout.timeout(5) { sleep 0.02 until page.evaluate("!!window.suadaTimeline") }
    page.evaluate(<<~JS)
      window.part = selector => document.querySelector('.suada-host').shadowRoot
        .querySelector('.suada-frame').lastElementChild.querySelector(selector);
      window.clock = () => part('.suada-countdown button:enabled');
      window.reveal = () => part('.suada-reveal button:not([hidden])');
      window.answer = () => part('.suada-reveal p:last-of-type');
      window.pick = () => part('.suada-picker button:not([hidden])').click();
      window.choice = () => part('.suada-picker li[aria-current="true"]')?.textContent;
      window.now = 0;
      performance.now = () => now;
    JS
    expect(page.evaluate("[clock().textContent, reveal().ariaExpanded, answer().hidden, choice() || null]"))
      .to eq(["00:03", "false", true, nil])
    expect(page.evaluate("clock().click(); now = 1000; clock().click(); [clock().textContent, clock().ariaPressed]"))
      .to eq(["00:02", "false"])
    page.evaluate("now = 9000; clock().click(); now = 11000")
    Timeout.timeout(5) { sleep 0.02 until page.evaluate("clock().textContent === '00:00' && clock().ariaPressed === 'false'") }
    expect(page.evaluate("clock().click(); [clock().textContent, clock().ariaPressed]")).to eq(["00:03", "true"])
    page.evaluate("window.addEventListener('keydown', e => { if (e.key === 'Enter') window.advanced = true }); reveal().focus()")
    page.keyboard.type(:enter)
    expect(page.evaluate("[reveal().ariaExpanded, answer().hidden, !!window.advanced]")).to eq(["true", false, false])
    expect(page.evaluate("reveal().click(); answer().hidden")).to be(true)
    expect(page.evaluate("pick(); window.firstPick = choice(); pick(); [firstPick, choice()]")).to contain_exactly("Tea", "Coffee")
    page.evaluate("reveal().click(); Suada.navigate('next')")
    page.evaluate("Suada.navigate('prev')")
    expect(page.evaluate("[clock().textContent, clock().ariaPressed, answer().hidden, choice() || null]"))
      .to eq(["00:03", "false", true, nil])
  ensure
    page&.quit
  end
end
