# frozen_string_literal: true

require "commonmarker"
require "json"
require "nokogiri"
require "open3"
require "tmpdir"
require "suada"
require "suada/cli"

RSpec.describe "the documentation site" do
  before(:context) do
    @site = Pathname(Dir.mktmpdir)
    script = File.expand_path("../../site/build.rb", __dir__)
    output, status = Open3.capture2e(RbConfig.ruby, script, @site.to_s)
    raise output unless status.success?
  end

  after(:context) { FileUtils.remove_entry(@site) }

  def page(path)
    @pages ||= {}
    @pages[path] ||= Nokogiri::HTML5(@site.join(path).read)
  end

  it "links the demo to the tutorial, layout reference and manual" do
    landing = page("index.html")
    expect(landing.at_css("a.guide")["href"]).to eq("./docs/")
    expect(landing.at_css('link[rel="icon"]')["href"]).to eq("./suada.svg")
    expect(@site.join("suada.svg").read).to eq(File.read(File.expand_path("../../docs/images/suada.svg", __dir__)))
    expect(landing.at_css('a[href="./reference/"]')).not_to be_nil
    steps = JSON.parse(@site.join("manifest.json").read)["slides"][0]["steps"]
    expect(landing.css(".source [data-step]").size).to eq(steps)
    expect(page("docs/index.html").at_css('a[href="syntax.html#layout-contracts"]')).not_to be_nil
    expect(page("docs/syntax.html").at_css("#layout-contracts").text).to eq("Layout contracts")
    expect(@site.join("docs/e2e-checklist.html").read).to include("stage.html")
  end

  it "covers every command and diagnostic in the web and standalone references" do
    cli = page("docs/cli.html")
    expect(cli.css("h2").map(&:text)).to match_array(Suada::CLI::COMMANDS.keys.map { |name| "suada #{name}" })
    index = page("reference/index.html")
    expect(index.at_css('a[download]')["href"]).to eq("manual.html")
    expect(index.at_css('a[download][href="slides.css"]')).not_to be_nil
    expect(@site.join("reference/slides.css").read).to include("--suada-morph-duration", ".suada-slide .suada-hero")
    manual = page("reference/manual.html")
    icon = manual.at_css('link[rel="icon"]')
    expect(icon&.[]("href")).to eq("data:image/svg+xml;base64,#{[@site.join("suada.svg").binread].pack("m0")}")
    expect(manual.text).to include(Suada::VERSION, "suada build", "Suada.compile", "suada.yml")
    expect(manual.css('script, link[rel="stylesheet"], img[src]')).to be_empty
    expect(manual.css("a[href]").map { |a| a["href"] }).to all(match(/\A(?:#|https:)/))
    %w[syntax components configuration cli api diagnostics].each do |slug|
      expect(index.at_css("a[href='../docs/#{slug}.html']")).not_to be_nil
      expect(manual.at_css("article##{slug}")).not_to be_nil
    end
    Suada::Diagnostics::EXPLANATIONS.each do |code, explanation|
      expect(page("docs/diagnostics.html").at_css("##{code}").text).to include(explanation)
      expect(manual.at_css("#diagnostics-#{code}").text).to include(explanation)
    end
  end

  it "shows every cell of the tables in the guides" do
    Dir[File.expand_path("../../docs/*.md", __dir__)].each { |file| expect(Suada::Lint.send(:lost_text, file)).to eq([]), file }
  end

  it "resolves every guide, search result, asset and internal link under a project subdirectory" do
    guides = Dir[File.expand_path("../../docs/*.md", __dir__)].map { |f| File.basename(f, ".md") + ".html" }
    guides << "diagnostics.html"
    expect(page("docs/index.html").css(".doc-nav a").map { |a| a["href"] }).to match_array(guides)
    results = JSON.parse(@site.join("search.json").read).map { |entry| entry.fetch("url") }
    expect(results).to include("docs/cli.html#suada-build", "docs/diagnostics.html#SU0813")
    @site.glob("{index.html,docs/*.html,reference/*.html,gallery/index.html}").each do |file|
      name = file.relative_path_from(@site).to_s
      doc = page(name)
      ids = doc.css("[id]").map { |node| node["id"] }
      expect(ids).to eq(ids.uniq), name
      links = doc.css("[href],[src]").map { |node| node["href"] || node["src"] }
      links.concat(results) if name == "index.html"
      links.each do |href|
        next if href.start_with?("https://", "data:image/svg+xml;base64,")

        path, anchor = href.split("#", 2)
        target = path.empty? ? file : file.dirname.join(path).cleanpath
        target = target.join("index.html") if target.directory?
        expect(target.to_s).to start_with("#{@site}/")
        expect(target.file?).to be(true), "#{name} links to #{href}"
        next unless anchor

        destination = page(target.relative_path_from(@site).to_s)
        expect(destination.at_css("[id='#{anchor}']")).not_to be_nil, "#{name} links to #{href}"
      end
    end
  end

  it "renders the exact Markdown from each example in a self-contained Suada viewer" do
    chapter = page("docs/components.html")
    titles = chapter.css("h2").map(&:text)
    expect(titles).not_to be_empty
    expect(chapter.css('pre[lang="markdown"] + iframe').map { |frame| frame["title"] }).to eq(titles)
    windows = chapter.css(".example-window")
    expect(windows.size).to eq(titles.size)
    expect(windows.map { |window| window.at_css(".show-preview input[checked]")["name"] }.uniq.size).to eq(titles.size)
    source = File.read(File.expand_path("../../docs/components.md", __dir__))
    markdown = Nokogiri::HTML5.fragment(Commonmarker.to_html(source, options: { render: { github_pre_lang: true } }, plugins: { syntax_highlighter: nil }))
    expect(windows.css("pre code").map(&:text)).to eq(markdown.css('pre[lang="markdown"] code').map(&:text))
    windows.each do |window|
      expect(window.at_css(".show-code input")["name"]).to eq(window.at_css(".show-preview input")["name"])
    end
    embeds = chapter.css("iframe").map { |frame| frame["srcdoc"] }
    expect(page("reference/manual.html").css("#components iframe").map { |frame| frame["srcdoc"] }).to eq(embeds)
    slides = embeds.map do |html|
      viewer = Nokogiri::HTML5(html)
      payload = JSON.parse(viewer.at_css("#suada-deck").text)
      count = payload.fetch("slides").first.fetch("steps")
      expect(viewer.css("button[data-to]").size).to eq(count > 1 ? 2 : 0)
      expect(payload.fetch("slideCount")).to eq(1)
      payload.fetch("slides").first
    end
    expect(slides.map { |slide| slide.fetch("steps") }.max).to be > 1
    expect(slides.map { |slide| slide.fetch("html") }.join).to include("<table", "<video", "<audio", "<math", "data-component")
  end

  it "shows a working example for every built-in in both manuals" do
    manual = page("reference/manual.html")
    switches = manual.css(".show-preview input").map { |input| input["name"] }
    expect(switches.uniq).to eq(switches)
    components = %w[standard-components diagrams structures stopwatch].flat_map do |slug|
      chapter = page("docs/#{slug}.html")
      expect(chapter.at_css('link[href="../examples.css"]')).not_to be_nil
      embeds = chapter.css("iframe").map { |frame| frame["srcdoc"] }
      expect(manual.css("##{slug} iframe").map { |frame| frame["srcdoc"] }).to eq(embeds)
      embeds.map do |html|
        slide = JSON.parse(Nokogiri::HTML5(html).at_css("#suada-deck").text).fetch("slides").first
        Nokogiri::HTML5.fragment(slide.fetch("html")).at_css("[data-component]")["data-component"]
      end
    end
    expect(components.uniq).to match_array(Suada::Components::STYLES.values.flatten)
  end

  it "fits each slide and its controls at every step, including on narrow screens" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    require_relative "../support/chrome"
    require "timeout"

    browser = Chrome.start(timeout: 15)
    tab = browser.create_page
    { 320 => 14, 390 => 15, 1366 => 18 }.each do |width, minimum|
      tab.command("Emulation.setDeviceMetricsOverride", width:, height: 900, deviceScaleFactor: 1, mobile: false)
      tab.go_to("file://#{@site}/reference/manual.html")
      Timeout.timeout(10) do
        sleep 0.05 until tab.evaluate('[...document.querySelectorAll(".example-preview")].every(f => f.contentWindow.suadaTimeline && f.contentWindow.Suada?.state().step === 1)')
      end
      errors = tab.evaluate(<<~JS)
        Promise.all([...document.querySelectorAll(".example-preview")].map(async frame => {
          const w = frame.contentWindow, doc = frame.contentDocument;
          const group = frame.closest(".example-window");
          const toggle = group.querySelector(".example-switch").getBoundingClientRect();
          const control = doc.querySelector("nav button").getBoundingClientRect();
          const failures = [];
          if (toggle.right > frame.getBoundingClientRect().left + control.left) failures.push("controls overlap");
          const host = doc.querySelector(".suada-host").shadowRoot;
          let initialPositions;
          for (let step = 1; step <= w.Suada.state().steps; step++) {
            await w.suadaTimeline.show(0, step);
            const slide = host.querySelector(".suada-frame").lastElementChild;
            const box = slide.getBoundingClientRect();
            if (Math.abs(box.width - frame.clientWidth) > 2 || box.top > 1) failures.push("unused space");
            if (parseFloat(w.getComputedStyle(slide).fontSize) * box.width / slide.offsetWidth < #{minimum}) failures.push("small text");
            for (const [selector, pseudo] of [
              [".suada-timeline li:not(:last-child), .suada-pipeline li + li, .suada-chain li + li, .suada-branch li, .suada-anatomy td + td, :is(.suada-stack, .suada-queue) .suada-action", "::before"],
              [".suada-timeline li, .suada-transform > :nth-child(2), .suada-linked-list li:not(:last-child), .suada-map td:first-child, .suada-sequence tbody td:last-child", "::after"]
            ]) {
              for (const el of slide.querySelectorAll(selector)) {
                const style = w.getComputedStyle(el, pseudo);
                if (style.display === "none" || style.content !== '""') failures.push("missing or text connector");
              }
            }
            const nodes = [...slide.querySelectorAll(".suada-transform > div, .suada-pipeline li, .suada-branch li")];
            const positions = nodes.map(el => {
              const rect = el.getBoundingClientRect();
              return [rect.left, rect.width, rect.top + rect.height / 2].map(Math.round);
            });
            initialPositions ||= JSON.stringify(positions);
            if (initialPositions !== JSON.stringify(positions)) failures.push("moving columns");
            if (positions.some(p => Math.abs(p[2] - positions[0][2]) > 1)) failures.push("misaligned nodes");
            for (const sequence of slide.querySelectorAll(".suada-sequence")) {
              const centers = new Map([...sequence.querySelectorAll(".suada-actors span")].map(actor => {
                const r = actor.getBoundingClientRect();
                return [actor.textContent, r.left + r.width / 2];
              }));
              for (const row of sequence.querySelectorAll("tbody tr")) {
                const [from, to, message] = row.cells;
                const r = message.getBoundingClientRect();
                const start = centers.get(from.textContent.trim()), end = centers.get(to.textContent.trim());
                if (Math.abs(r.left - Math.min(start, end)) > 1 || Math.abs(r.right - Math.max(start, end)) > 1) failures.push("misaligned arrow");
              }
            }
            for (const strip of slide.querySelectorAll(".suada-strip")) {
              for (const segment of strip.children) {
                if (Math.abs(segment.offsetWidth - strip.offsetWidth * Number(segment.dataset.share) / 100) > 1) failures.push("incorrect share");
              }
            }
            for (const row of slide.querySelectorAll(".suada-waterfall tbody tr")) {
              const bar = w.getComputedStyle(row, "::before");
              if (!(parseFloat(bar.width) > 0) || Math.abs(parseFloat(bar.marginLeft) / parseFloat(bar.width) -
                  Number(row.cells[1].textContent) / Number(row.cells[2].textContent)) > .01) failures.push("incorrect task timing");
            }
            for (const chart of slide.querySelectorAll(".suada-bars")) {
              const cells = [...chart.querySelectorAll("tbody td:last-child")];
              const widths = cells.map(cell => parseFloat(w.getComputedStyle(cell, "::before").width));
              const values = cells.map(cell => Number(cell.textContent));
              const scale = Math.max(...widths) / Math.max(...values);
              if (!(scale > 0) || widths.some((width, i) => Math.abs(width - values[i] * scale) > 1)) failures.push("incorrect bar scale");
            }
            for (const el of slide.querySelectorAll("*:not(:is(.suada-line, .suada-flowchart) > :is(table, ul, ol), :is(.suada-line, .suada-flowchart) > :is(table, ul, ol) *, .suada-stacks + table, .suada-stacks + table *)")) {
              const r = el.getBoundingClientRect();
              if (r.width && r.height && Math.max(box.left-r.left, box.top-r.top, r.right-box.right, r.bottom-box.bottom) > 1) {
                failures.push("step " + step + " clips " + el.tagName);
                break;
              }
            }
          }
          return failures.map(issue => frame.title + " " + issue);
        }))
      JS
      expect(errors.flatten).to be_empty, "#{width}px: #{errors.flatten.join(', ')}"
    end
  ensure
    browser&.quit
  end

  it "builds each gallery deck" do
    links = page("gallery/index.html").css(".example-title").map { |anchor| anchor["href"] }
    expect(links).to contain_exactly(*%w[eclipse/ motion/ motion-v2/ math/ content/ light/ dark/ talk/])
    links.each do |link|
      manifest = JSON.parse(@site.join("gallery", link, "manifest.json").read)
      expect(manifest.fetch("slides")).not_to be_empty
    end
  end
end
