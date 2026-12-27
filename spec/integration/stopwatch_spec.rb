# frozen_string_literal: true

require_relative "../support/chrome"
require "timeout"
require "tmpdir"
require "suada"

RSpec.describe "the slide stopwatch" do
  it "outputs a static clock until the viewer mounts it, and rejects a body" do
    Dir.mktmpdir do |dir|
      source = File.join(dir, "deck.md")
      File.write(source, "# Time\n::: {use=stopwatch}\n:::\n")
      deck = Suada.compile(source)
      fragment = Nokogiri::HTML5.fragment(deck.slides.first.html)
      expect(fragment.at_css(".suada-stopwatch button[disabled]").text).to eq("00:00")
      expect(deck.css).to include(".suada-stopwatch button")
      File.write(source, "# Time\n::: {use=stopwatch}\nIgnored text\n:::\n")
      expect { Suada.compile(source) }.to raise_error(Suada::BuildError, /stopwatch/)
    end
  end

  it "keeps elapsed time across steps and slides and only handles T while visible" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    Dir.mktmpdir do |dir|
      source = File.join(dir, "deck.md")
      File.write(source, <<~MARKDOWN)
        # Start
        ::: {use=stopwatch}
        :::
        +++
        # Break

        ---

        # Finish
        ::: {use=stopwatch}
        :::
      MARKDOWN
      html = File.join(dir, "talk.html")
      Suada::Emitter::Static.single_file(Suada.compile(source), html)
      page = Chrome.start
      page.go_to("file://#{html}")
      Timeout.timeout(5) { sleep 0.02 until page.evaluate("!!window.suadaTimeline") }
      page.evaluate(<<~JS)
        window.clock = () => document.querySelector('.suada-host').shadowRoot
          .querySelector('.suada-frame').lastElementChild.querySelector('.suada-stopwatch button');
        window.now = 0;
        performance.now = () => now;
      JS
      expect(page.evaluate("[clock().textContent, clock().ariaPressed, clock().disabled]")).to eq(["00:00", "false", false])
      %w[repeat ctrlKey].each do |flag|
        page.evaluate("window.dispatchEvent(new KeyboardEvent('keydown', {key:'t', #{flag}:true}))")
        expect(page.evaluate("clock().ariaPressed")).to eq("false")
      end
      page.keyboard.type("t")
      expect(page.evaluate("clock().ariaPressed")).to eq("true")
      page.evaluate("now = 61000")
      Timeout.timeout(5) { sleep 0.02 until page.evaluate("clock().textContent === '01:01'") }
      page.evaluate("Suada.navigate('next')")
      expect(page.evaluate("clock()")).to be_nil
      page.keyboard.type("t")
      page.evaluate("now = 65000; Suada.navigate('next')")
      expect(page.evaluate("clock().textContent")).to eq("01:05")
      page.evaluate("clock().click()")
      expect(page.evaluate("clock().ariaPressed")).to eq("false")
      page.evaluate("now = 68000; clock().click()")
      expect(page.evaluate("[clock().textContent, clock().ariaPressed]")).to eq(["01:05", "true"])
    ensure
      page&.quit
    end
  end
end
