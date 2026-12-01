# frozen_string_literal: true

require "ferrum"
require "tmpdir"
require "webrick"
require "timeout"
require "fileutils"
require "json"

RSpec.describe "step navigation in the browser" do
  def wait_for(&block)
    Timeout.timeout(5) { sleep 0.02 until block.call }
  end

  around do |example|
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    Dir.mktmpdir do |dir|
      FileUtils.cp_r(Dir[File.expand_path("../../lib/suada/assets/*", __dir__)], dir)
      File.write(File.join(dir, "suada.css"), ".suada-slide { margin:0; width:100%; height:100%; position:relative }")
      File.write(File.join(dir, "notes.json"), '{"notes":{}}')
      slides = %w[intro outro].map.with_index do |key, index|
        src = "#{key}.html"
        File.write(File.join(dir, src), [1, 2].map do |n|
          %(<section class="suada-slide" data-step="#{n}" data-transition="cut"><h1>#{key} #{n}</h1></section>)
        end.join)
        { key: key, index: index, steps: 2, src: src }
      end
      File.write(File.join(dir, "manifest.json"), JSON.generate(version: 2, slides: slides, canvasWidth: 800, canvasHeight: 450))
      @server = WEBrick::HTTPServer.new(Port: 0, BindAddress: "127.0.0.1", DocumentRoot: dir,
                                       Logger: WEBrick::Log.new(File::NULL), AccessLog: [])
      thread = Thread.new { @server.start }
      begin
        @url = "http://127.0.0.1:#{@server.config[:Port]}"
        @chrome = Ferrum::Browser.new(timeout: 6)
        @page = @chrome.create_page
        example.run
      ensure
        @chrome&.quit
        @server.shutdown
        thread.join
      end
    end
  end

  def current_title
    @page.evaluate("document.querySelector('#stage .suada-host')?.shadowRoot?.querySelector('h1')?.textContent")
  end

  it "opens a step by its hash, navigates across slides and fetches each fragment once" do
    @page.go_to("#{@url}/#intro/2")
    wait_for { current_title == "intro 2" }
    @page.evaluate("window.steps = []; window.slides = []; addEventListener('suada:stepchange', e => steps.push(e.detail.step)); addEventListener('suada:slidechange', e => slides.push(e.detail.key))")
    @page.keyboard.type(:right)
    wait_for { @page.evaluate("location.hash") == "#outro" }
    @page.keyboard.type(:left)
    wait_for { @page.evaluate("location.hash") == "#intro/2" }
    @page.keyboard.type(:left)
    wait_for { @page.evaluate("location.hash") == "#intro" }
    expect(@page.evaluate("steps")).to eq([1, 2, 1])
    expect(@page.evaluate("slides")).to eq(%w[outro intro])
    expect(@page.evaluate("performance.getEntriesByName(location.origin+'/intro.html').length")).to eq(1)
  end

  it "synchronizes the step within a slide and previews the following step" do
    @page.go_to("#{@url}/presenter.html")
    wait_for { @page.evaluate("document.querySelector('#next .suada-host')?.shadowRoot?.querySelector('h1')?.textContent") == "intro 2" }
    @page.at_css("#audience").click
    audience = nil
    wait_for do
      audience = @chrome.default_context.pages.find { |page| page.url.end_with?("/present.html#intro") }
    end
    @page.keyboard.type(:right)
    wait_for { audience.evaluate("location.hash") == "#intro/2" }
    expect(@page.at_css("#position").text).to include("2 / 2")
  end
end
