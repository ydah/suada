# frozen_string_literal: true

require_relative "../support/chrome"
require "timeout"
require "tmpdir"

RSpec.describe "preview and presentation in Chrome" do
  def eventually(&)
    Timeout.timeout(10) do
      loop do
        begin
          break if yield
        rescue Ferrum::NodeNotFoundError, Ferrum::NoExecutionContextError
          # Reloads temporarily detach the document.
        rescue Ferrum::BrowserError => e
          # A window can close between listing the pages and asking one of them.
          raise unless e.message.include?("Session with given id not found")
        end
        sleep 0.05
      end
    end
  end

  def with_server(mode, deck)
    reader, writer = IO.pipe
    exe = File.expand_path("../../exe/suada", __dir__)
    child = Process.spawn(RbConfig.ruby, exe, mode, deck, "--no-open", out: writer)
    writer.close
    url = Timeout.timeout(8) { reader.gets }.to_s.strip
    expect(url).to start_with("http://127.0.0.1:")
    yield url
  ensure
    reader&.close
    writer&.close unless writer&.closed?
    if child && !Process.waitpid(child, Process::WNOHANG)
      Process.kill("KILL", child)
      Process.wait(child)
    end
  end

  def talk(last)
    <<~MARKDOWN
      <!-- {"key":"first"} -->
      # First

      <!-- 日本語のノート -->

      ---

      <!-- {"skip":true} -->
      # Hidden

      ---

      <!-- {"key":"last"} -->
      # #{last}
    MARKDOWN
  end

  it "keeps the slide through failed edits, then synchronizes both presentation windows" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, talk("Last"))
      chrome = Chrome.start(timeout: 8)
      begin
        page = chrome.create_page
        with_server("preview", path) do |url|
          page.go_to(url + "#last")
          title = "document.querySelector('#stage')?.firstElementChild?.shadowRoot?.querySelector('h1')?.textContent"
          eventually { page.evaluate(title) == "Last" }
          page.keyboard.type("o")
          eventually { page.evaluate("!document.querySelector('#overview').hidden") }
          page.keyboard.type(:escape)
          eventually { page.evaluate("document.querySelector('#overview').hidden") }
          File.write(path, "<b>broken</b>")
          eventually { page.evaluate("document.querySelector('#error')?.textContent?.includes('error:')") }
          File.write(path, talk("Updated"))
          eventually { page.evaluate(title) == "Updated" && page.evaluate("location.hash") == "#last" }
          File.write(path, talk("Updated").sub("# First", "# Changed"))
          eventually { page.evaluate(title) == "Changed" && page.evaluate("location.hash") == "#first" }
          File.write(path, talk("Again").sub("# First", "# Changed again"))
          eventually { page.evaluate(title) == "Changed again" }
          expect(page.evaluate("location.hash")).to eq("#first")
          page.go_to("about:blank")
        end
        with_server("present", path) do |url|
          page.go_to(url)
          eventually { page.evaluate("document.querySelector('#notes')?.textContent") == "日本語のノート" }
          page.at_css("#audience").click
          audience = nil
          eventually do
            audience = chrome.default_context.pages.find { |p| p.evaluate("location.pathname") == "/present.html" }
            audience && audience.evaluate("location.hash") == "#first"
          end
          page.command("Page.bringToFront") # Chrome delays each mouse event by five seconds in a hidden tab.
          page.at_css('[data-to="next"]').click
          eventually { audience.evaluate("location.hash") == "#last" }
          audience.keyboard.type(:left)
          eventually { page.evaluate("location.hash") == "#first" }
          page.at_css("#timer").click
          eventually { page.evaluate("document.querySelector('#clock').textContent") == "0:01" }
          page.at_css("#timer").click
          eventually { page.evaluate("document.querySelector('#timer').getAttribute('aria-pressed')") == "false" }
          page.at_css("#end").click
          eventually { chrome.default_context.pages.none? { |p| p.evaluate("location.pathname") == "/present.html" } }
        end
      ensure
        chrome.quit
      end
    end
  end

  it "shows the current step's private Markdown notes in the presenter" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, <<~MARKDOWN)
        ---
        notes: step
        ---
        # Opening

        <!--
        **Shared speaker reminder**
        #{"- Point\n" * 40}-->

        +++
        # Middle

        <!-- - Middle cue -->

        +++
        # Closing
      MARKDOWN
      chrome = Chrome.start(timeout: 8)
      begin
        presenter = chrome.create_page
        with_server("present", path) do |url|
          presenter.go_to(url)
          eventually { presenter.evaluate("document.querySelector('#notes strong')?.textContent") == "Shared speaker reminder" }
          expect(presenter.evaluate("document.querySelector('#step-notes').hidden")).to be(true)

          presenter.at_css('[data-to="next"]').click
          eventually { presenter.evaluate("document.querySelector('#step-notes li')?.textContent") == "Middle cue" }
          expect(presenter.evaluate("document.querySelector('#notes strong').textContent")).to eq("Shared speaker reminder")
          fits = "document.documentElement.scrollHeight <= innerHeight && " \
                 "document.querySelector('#step-notes').getBoundingClientRect().bottom <= document.querySelector('footer').getBoundingClientRect().top"
          expect(presenter.evaluate(fits)).to be(true)

          presenter.at_css("#audience").click
          audience = nil
          eventually do
            audience = chrome.default_context.pages.find { |page| page.evaluate("location.pathname") == "/present.html" }
            audience && audience.evaluate("location.hash") == "#opening/2"
          end
          expect(audience.evaluate("document.body.textContent")).not_to include("Shared speaker reminder", "Middle cue")
          end_label = "getComputedStyle(document.querySelector('#next'), '::after').content"
          expect(presenter.evaluate(end_label)).to eq("none")
          fetched_notes = audience.evaluate("performance.getEntriesByType('resource').some(entry => new URL(entry.name).pathname === '/notes.json')")
          expect(fetched_notes).to be(false)

          audience.keyboard.type(:right)
          eventually { presenter.evaluate("document.querySelector('#step-notes').hidden && !document.querySelector('#step-notes').textContent") }
          eventually { presenter.evaluate(end_label) == '"End of slides"' }
          expect(presenter.evaluate("document.querySelector('#notes strong').textContent")).to eq("Shared speaker reminder")

          audience.keyboard.type(:left)
          eventually { presenter.evaluate("document.querySelector('#step-notes li')?.textContent") == "Middle cue" }
          presenter.command("Emulation.setDeviceMetricsOverride", width: 390, height: 740, deviceScaleFactor: 1, mobile: true)
          eventually { presenter.evaluate("innerWidth") == 390 }
          compact = "document.querySelector('footer').offsetHeight < 100 && " \
                    "document.querySelector('#step-notes').getBoundingClientRect().top < document.querySelector('#notes').getBoundingClientRect().top"
          expect(presenter.evaluate(compact)).to be(true)
        end
      ensure
        chrome.quit
      end
    end
  end
end
