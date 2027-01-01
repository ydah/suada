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

  it "keeps the numbers of stacked bars readable on any accent and hides those without room" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    require_relative "../support/chrome"

    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p("#{dir}/css")
      slide = "# Share\n\n::: {use=bars variant=stacked}\n| Year | A | B | C | D |\n|---|---|---|---|---|\n| 2025 | 100 | 100 | 100 | 100 |\n| 2026 | 100 | 100 | 2 | 100 |\n:::\n"
      { "light" => nil, "dark" => nil, "navy" => "#001f5c", "yellow" => "#ffe45c" }.each do |name, accent|
        File.write("#{dir}/css/slides.css", accent ? ".suada-slide { --accent: #{accent}; }\n" : "")
        File.write("#{dir}/deck.md", "---\ntheme: #{accent ? 'light' : name}\n---\n#{slide}")
        expect { expect(Suada::CLI.start(%W[lint #{dir}/deck.md])).to eq(0) }.not_to output(/SU\d+/).to_stderr
      end
      expect(Suada::CLI.start(%W[build --single-file #{dir}/one.html #{dir}/deck.md])).to eq(0)
      browser = Chrome.start(timeout: 15)
      page = browser.create_page
      page.go_to("file://#{dir}/one.html")
      Timeout.timeout(5) { sleep 0.02 until page.evaluate("!!document.querySelector('.suada-host')?.shadowRoot.querySelector('.suada-parts')") }
      shown = page.evaluate("[...document.querySelector('.suada-host').shadowRoot.querySelectorAll('.suada-parts')].map(bar => [...bar.querySelectorAll('[data-room]')].filter(part => part.getClientRects().length).map(part => part.textContent))")
      expect(shown).to eq([%w[100 100 100 100], %w[100 100 100]])
    ensure
      browser&.quit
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

  it "draws negative bars from zero and keeps short values on one line" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    require_relative "../support/chrome"

    Dir.mktmpdir do |dir|
      metrics = { "left" => "¥4.82 億", "middle" => "¥0.61 億", "right" => "-2.1%" }.map { |slot, value| "::: {slot=#{slot}}\n::: {use=metric}\n#{value}\n\nA caption\n:::\n:::\n" }
      File.write("#{dir}/deck.md", <<~MD)
        # Bars

        ::: {use=bars}
        | Shop | Change |
        | --- | --- |
        | A | 30 |
        | B | -10 |
        :::

        ---

        <!-- {"layout":"columns"} -->
        # Metrics

        #{metrics.join("\n")}
        ---

        # Table

        | 課題 | 打ち手 | 期限 |
        | --- | --- | --- |
        | 客数の減少 | 平日限定の回数券を 20 店舗で試し、結果を見て全国の店舗に広げるかどうかを 3 月の会議で決める | 2 月末 |

        ---

        # Timeline

        ::: {use=timeline}
        - **2026 年 4 月** Draft
        - **2026 年 12 月** Release
        :::

        ---

        # Row

        ::: {use=metric}
        - **$1,234,567** revenue
        - **99.95%** uptime in **all** regions
        - **¥4.82 億** sales
        :::

        ---

        # Stages

        ::: {use=pipeline}
        - Working directory
        - Staging area
        - Local repository
        - Shared repository
        :::
      MD
      expect(Suada::CLI.start(%W[build --single-file #{dir}/one.html #{dir}/deck.md])).to eq(0)
      browser = Chrome.start(timeout: 15)
      page = browser.create_page
      show = lambda do |key, selector, script|
        page.go_to("about:blank")
        page.go_to("file://#{dir}/one.html##{key}")
        Timeout.timeout(5) { sleep 0.02 until page.evaluate("!!document.querySelector('.suada-host')?.shadowRoot.querySelector('#{selector}')") }
        page.evaluate("[...document.querySelector('.suada-host').shadowRoot.querySelectorAll('#{selector}')].map(#{script})")
      end
      lines = "node => { const text = document.createRange(); text.selectNodeContents(node); return new Set([...text.getClientRects()].map(box => Math.round(box.top))).size; }"
      bars = show.call("bars", ".suada-bars td:last-child", "cell => { const bar = getComputedStyle(cell, '::before'); return [parseFloat(bar.marginLeft), parseFloat(bar.width)]; }")
      (from, plus), (start, minus) = bars
      expect([start, from, plus]).to match([0, be_within(1).of(minus), be_within(2).of(minus * 3)])
      expect(show.call("metrics", ".suada-metric > :first-child", lines)).to eq([1, 1, 1])
      expect(show.call("table", "td:not(:nth-child(2))", lines)).to eq([1, 1])
      expect(show.call("row", ".suada-metrics strong:first-child", lines)).to eq([1, 1, 1])
      sizes = show.call("row", ".suada-metrics strong", "value => parseFloat(getComputedStyle(value).fontSize)")
      expect(sizes[2]).to be < sizes[1]
      tops = show.call("row", ".suada-metrics strong:first-child", "value => value.getBoundingClientRect().top")
      expect(tops.uniq.size).to eq(1)
      stages = show.call("stages", ".suada-pipeline :is(ul, li)", "node => { const box = node.getBoundingClientRect(); return [Math.round(box.top), Math.round(box.width)]; }")
      expect(stages.drop(1).map(&:first).tally.values).to eq([2, 2]), stages.inspect
      starts = show.call("timeline", ".suada-timeline li", "item => { const text = document.createRange(); text.setStart(item.lastChild, 1); text.setEnd(item.lastChild, 2); return text.getBoundingClientRect().left; }")
      expect(starts.last).to be_within(1).of(starts.first)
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

  it "keeps the text of a flowchart inside its boxes in narrow columns" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    require_relative "../support/chrome"

    Dir.mktmpdir do |dir|
      chart = "::: {use=flowchart}\n| From | To | Label |\n|---|---|---|\n| Order | Pay | |\n| Pay | Brew | accepted |\n| Brew | Counter | for here |\n| Brew | Rider | to go |\n:::"
      FileUtils.mkdir_p("#{dir}/layouts")
      slots = %w[one two three].map { |name| %(<div><slot name="#{name}" accepts="blocks code image media" arity="0..*"></slot></div>) }.join
      File.write("#{dir}/layouts/own.html", %(<section class="suada-slide"><h1><slot name="title" accepts="inline" arity="0..1"></slot></h1><div style="display:grid;grid-template-columns:repeat(3,1fr)">#{slots}</div></section>))
      slides = { "columns" => %w[left middle right], "own" => %w[one two three] }.map do |layout, names|
        "<!-- {\"layout\":\"#{layout}\"} -->\n# #{layout}\n\n#{names.map { |name| "::: {slot=#{name}}\n#{chart}\n:::\n" }.join("\n")}"
      end
      File.write("#{dir}/deck.md", slides.join("\n---\n\n"))
      expect(Suada::CLI.start(%W[build --single-file #{dir}/one.html #{dir}/deck.md])).to eq(0)
      browser = Chrome.start(timeout: 15)
      %w[columns own].each do |key|
        page = browser.create_page
        page.go_to("file://#{dir}/one.html##{key}")
        Timeout.timeout(5) { sleep 0.02 until page.evaluate("document.querySelector('.suada-host')?.shadowRoot.querySelectorAll('.suada-box').length === 15") }
        outside = page.evaluate(<<~JS)
          [...document.querySelector('.suada-host').shadowRoot.querySelectorAll('.suada-box')].filter(box => {
            const text = box.firstElementChild.getBoundingClientRect(), frame = box.getBoundingClientRect();
            return text.top < frame.top || text.bottom > frame.bottom || text.left < frame.left || text.right > frame.right;
          }).map(box => box.textContent)
        JS
        expect(outside).to eq([])
      end
    ensure
      browser&.quit
    end
  end
end
