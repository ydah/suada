# frozen_string_literal: true

require "timeout"
require "tmpdir"
require "suada/cli"

RSpec.describe "charts beside other content" do
  it "fits three groups of four bars on a slide" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      File.write("#{dir}/deck.md", "# Shops\n\n::: {use=bars}\n```csv\nMonth,A,B,C,D\n#{%w[Jan Feb Mar].map { |month| "#{month},1,2,3,4\n" }.join}```\n:::\n")
      expect(Suada::CLI.start(%W[lint #{dir}/deck.md])).to eq(0)
    end
  end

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

        ::: {use=bars}
        | Shop | 2025 | 2026 |
        | --- | --- | --- |
        | Kyoto | 10 | 20 |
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
      bars, lines, groups = page.evaluate(<<~JS)
        (() => {
          const find = selector => document.querySelector('.suada-host').shadowRoot.querySelector(selector);
          const lines = selector => {
            const text = document.createRange();
            text.selectNodeContents(find(selector));
            return text.getClientRects().length;
          };
          return [
            ['.suada-bars td:last-child', '.suada-waterfall tbody tr'].map(selector => parseFloat(getComputedStyle(find(selector), '::before').width)),
            ['.suada-bars td:last-child', '.suada-end'].map(lines),
            ['th:nth-child(2)', 'th:nth-child(3)', 'td:nth-child(2)', 'td:nth-child(3)'].map(cell => {
              const element = find(`.suada-groups ${cell}`);
              return [getComputedStyle(element, '::before').backgroundColor, Math.round(element.getBoundingClientRect().top)];
            })
          ];
        })()
      JS
      expect([bars, lines]).to match([[be > 80, be > 80], [1, 1]])
      colors, tops = groups.transpose
      expect([colors.first(2), colors.uniq.size, tops[0] == tops[1], tops[2] < tops[3]]).to eq([colors.last(2), 2, true, true])
    ensure
      browser&.quit
    end
  end

  it "keeps the width of charts and the lines of code on a centered slide" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    require_relative "../support/chrome"

    Dir.mktmpdir do |dir|
      chart = "| Month | A |\n| --- | --- |\n| Jan | 1 |\n| Feb | 2 |\n"
      parts = { "bars" => chart, "line" => chart, "tree variant=right" => "- Release\n  - Notes\n", "code-wall" => "```ruby\ndef a\n  1\nend\n```\n\nOne\n" }
      File.write("#{dir}/deck.md", "<!-- {\"layout\":\"center\"} -->\n# Center\n\n#{parts.map { |name, body| "::: {use=#{name}}\n#{body}:::\n" }.join("\n")}")
      expect(Suada::CLI.start(%W[build --single-file #{dir}/one.html #{dir}/deck.md])).to eq(0)
      browser = Chrome.start(timeout: 15)
      page = browser.create_page
      page.go_to("file://#{dir}/one.html")
      Timeout.timeout(5) { sleep 0.02 until page.evaluate("!!document.querySelector('.suada-host')?.shadowRoot.querySelector('.suada-tree')") }
      widths, align = page.evaluate(<<~JS)
        (() => {
          const root = document.querySelector('.suada-host').shadowRoot;
          const width = selector => root.querySelector(selector).getBoundingClientRect().width;
          return [['.suada-bars', '.suada-plot', '.suada-tree'].map(selector => width(selector) / width('.suada-slide')), getComputedStyle(root.querySelector('pre')).textAlign];
        })()
      JS
      expect([widths, align]).to match([all(be > 0.7), "start"])
    ensure
      browser&.quit
    end
  end
end
