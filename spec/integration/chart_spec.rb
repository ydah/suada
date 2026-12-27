# frozen_string_literal: true

require "timeout"
require "tmpdir"
require "suada/cli"

RSpec.describe "charts beside other content" do
  it "keeps bars visible and numbers and names on one line when a column has long labels" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    require_relative "../support/chrome"

    Dir.mktmpdir do |dir|
      label = "Customers who came back within one month"
      File.write("#{dir}/deck.md", <<~MD)
        ---
        theme: talk
        ---
        <!-- {"layout":"columns"} -->
        # Charts

        ::: {slot=left}
        ::: {use=bars}
        | Item | Count |
        | --- | --- |
        | #{label} | 1,234,567 |
        :::

        ::: {use=line}
        | Month | 2025 | 2026 |
        | --- | --- | --- |
        | Jan | 120 | 180 |
        | Feb | 145 | 340 |
        :::
        :::

        ::: {slot=right}
        ::: {use=waterfall}
        | Task | Start | Time |
        | --- | --- | --- |
        | #{label} | 0 | 10 |
        :::
        :::
      MD
      expect(Suada::CLI.start(%W[build --single-file #{dir}/one.html #{dir}/deck.md])).to eq(0)
      browser = Chrome.start(timeout: 15)
      page = browser.create_page
      page.go_to("file://#{dir}/one.html")
      Timeout.timeout(5) { sleep 0.02 until page.evaluate("!!document.querySelector('.suada-host')?.shadowRoot.querySelector('.suada-waterfall')") }
      bars, lines = page.evaluate(<<~JS)
        (() => {
          const find = selector => document.querySelector('.suada-host').shadowRoot.querySelector(selector);
          const lines = selector => {
            const text = document.createRange();
            text.selectNodeContents(find(selector));
            return text.getClientRects().length;
          };
          return [
            ['.suada-bars td:last-child', '.suada-waterfall tbody tr'].map(selector => parseFloat(getComputedStyle(find(selector), '::before').width)),
            ['.suada-bars td:last-child', '.suada-end'].map(lines)
          ];
        })()
      JS
      expect([bars, lines]).to match([[be > 80, be > 80], [1, 1]])
    ensure
      browser&.quit
    end
  end
end
