# frozen_string_literal: true

require_relative "../support/chrome"
require "tmpdir"
require "shellwords"
require "timeout"

RSpec.describe "live preview updates in Chrome" do
  def wait_for(&)
    Timeout.timeout(12) { sleep 0.01 until yield }
  end

  it "suggests how to improve the step on screen and follows the lint rules of the deck" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, "<!-- {\"key\":\"long\"} -->\n# Long\n\n#{(1..20).map { |i| "- #{i}" }.join("\n")}\n\n---\n\n<!-- _class: lead -->\n# Fine\n\nText\n\n+++ {carry}\n\nMore\n")
      reader, writer = IO.pipe
      child = Process.spawn(RbConfig.ruby, File.expand_path("../../exe/suada", __dir__), "preview", path, "--no-open", out: writer)
      writer.close
      chrome = Chrome.start(timeout: 8)
      page = chrome.create_page
      page.go_to(Timeout.timeout(10) { reader.gets }.to_s.strip)
      toggle = "document.querySelector('#review-toggle')"
      wait_for { page.evaluate("!#{toggle}.hidden && #{toggle}.textContent") == "1 to improve" }
      page.at_css("#review-toggle").click
      expect(page.evaluate("document.querySelector('#review').innerText")).to match(/overflows by \d+px\nshorten the content, divide the slide or set a smaller font_size for it \(line 1\)/)
      page.keyboard.type(:right)
      wait_for { page.evaluate("document.querySelector('#review').textContent.includes('_class')") }
      page.keyboard.type(:right)
      wait_for { page.evaluate("#{toggle}.hidden && document.querySelector('#review').hidden") }
      File.write(File.join(dir, "suada.yml"), "lint: {overflow: 'off'}\n")
      File.write(path, File.read(path).sub("# Long", "# Longer"))
      wait_for { page.evaluate("location.hash") == "#long" }
      sleep 1
      expect(page.evaluate("#{toggle}.hidden")).to be(true)
    ensure
      chrome&.quit
      reader&.close
      if child
        Process.kill("INT", child)
        Process.wait(child)
      end
    end
  end

  it "keeps the page, step, and overview through edits and restores the nearest slide after deletion" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      Dir.mkdir(File.join(dir, "css"))
      css = File.join(dir, "css", "test.css")
      File.write(css, "h1 {color: red}")
      first = "<!-- {\"key\":\"one\"} -->\n# One"
      second = "<!-- {\"key\":\"two\"} -->\n# [Two]{k=title mark=a}\n\n+++ {carry}\n\nDifferent"
      tail = (3..300).map { |n| "<!-- {\"key\":\"slide-#{n}\"} -->\n# Slide #{n}" }
      write_slides = ->(*slides) { File.write(path, slides.join("\n\n---\n\n")) }
      write_slides.call(first, second, *tail)
      editor = File.join(dir, "editor.rb")
      opened = File.join(dir, "opened")
      File.write(editor, 'File.write(ARGV.shift, ARGV.join("\n"))')
      env = { "EDITOR" => Shellwords.join([RbConfig.ruby, editor, opened]) }
      reader, writer = IO.pipe
      child = Process.spawn(env, RbConfig.ruby, File.expand_path("../../exe/suada", __dir__), "preview", path, "--no-open", out: writer)
      writer.close
      url = Timeout.timeout(10) { reader.gets }.to_s.strip
      chrome = Chrome.start(timeout: 8)
      page = chrome.create_page
      page.go_to("#{url}#two/2")
      root = "document.querySelector('#stage .suada-host')?.shadowRoot"
      wait_for { page.evaluate("#{root}?.querySelector('h1')?.textContent") == "Two" }
      page.execute("window.originalDocument = document; window.originalSlide = #{root}.querySelector('section')")
      node = "#{root}.querySelector('.slot-title')"
      page.execute("#{node}.dispatchEvent(new MouseEvent('click', {altKey: true, bubbles: true, composed: true}))")
      wait_for { File.exist?(opened) }
      line = File.readlines(path).index { |text| text.start_with?("# [Two]") } + 1
      expect(File.read(opened)).to eq("+#{line}\n#{path}")
      page.at_css("#inspect-toggle").click
      wait_for { page.evaluate("document.querySelector('#inspect-results')?.textContent.includes('two/2')") }
      page.execute("document.querySelector('#inspect-camera').click()")
      wait_for { page.evaluate("!!document.querySelector('#inspect-camera-guide')") }
      page.at_css("#inspect-arrangement summary").click
      expect(page.evaluate("document.querySelector('#inspect-layouts').textContent")).to include("overflow")
      page.execute("document.querySelector('#inspect-layouts button').click()")
      expect(page.evaluate("document.querySelector('#inspect-suggestion').textContent")).to include("text preserved", "overflow")
      page.execute("document.querySelector('#inspect-suggest').scrollIntoView({block:'center'})")
      page.at_css("#inspect-suggest").click
      expect(page.evaluate("document.querySelector('#inspect-suggestion').textContent")).not_to be_empty
      page.execute("document.querySelector('#inspect-animation summary').scrollIntoView({block:'center'})")
      page.at_css("#inspect-animation summary").click
      page.execute("document.querySelector('#inspect-motion').scrollIntoView({block:'center'})")
      page.at_css("#inspect-motion").click
      wait_for { page.evaluate("Number(document.querySelector('#inspect-seek')?.max) > 0") }
      expect(page.evaluate("document.querySelector('#inspect-keys').textContent")).to include("persist", "title")
      expect(page.evaluate("document.querySelector('#inspect-time').textContent")).to match(/[1-9]\d* animations/)
      page.at_css("#inspect-toggle").click
      wait_for { page.evaluate("#{root}.querySelectorAll('.suada-slide').length") == 1 }
      page.execute("window.originalSlide = #{root}.querySelector('section')")
      expect(page.evaluate("document.querySelectorAll('#overview .suada-host').length")).to eq(0)
      page.keyboard.type("f")
      wait_for { page.evaluate("!!document.fullscreenElement") }
      page.keyboard.type("f")
      wait_for { page.evaluate("!document.fullscreenElement") }
      page.keyboard.type("o")
      wait_for { page.evaluate("document.querySelectorAll('#overview .suada-host').length") > 0 }
      expect(page.evaluate("document.querySelectorAll('#overview .suada-host').length")).to be < 300
      markup = "#{root}.querySelector('.suada-mark').getBoundingClientRect().top"
      old_mark = page.evaluate(markup)
      File.write(css, "h1 {color: blue; margin-top: 120px}")
      wait_for { page.evaluate("getComputedStyle(#{root}.querySelector('h1')).color") == "rgb(0, 0, 255)" }
      wait_for { page.evaluate(markup) > old_mark + 10 }
      expect(page.evaluate("originalSlide === #{root}.querySelector('section')")).to be(true)
      expect(page.evaluate("document.querySelector('#overview').hidden")).to be(false)

      second = second.sub("Different", "Updated body")
      saved = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      write_slides.call(first, second, *tail)
      wait_for { page.evaluate("#{root}.textContent.includes('Updated body')") }
      if ENV["SUADA_PREVIEW_E2E_BUDGET_MS"]
        elapsed = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - saved) * 1000
        puts "Preview save to visible update, 300 slides: #{elapsed.round(1)} ms"
        expect(elapsed).to be <= Float(ENV.fetch("SUADA_PREVIEW_E2E_BUDGET_MS"))
      end
      expect(page.evaluate("location.hash")).to eq("#two/2")
      expect(page.evaluate("#{root}.querySelector('[data-suada-line]') !== null")).to be(true)
      write_slides.call(second, first, *tail)
      wait_for { page.evaluate("document.querySelector('#position').textContent.startsWith('1 /')") }
      expect(page.evaluate("location.hash")).to eq("#two/2")
      expect(page.evaluate("document.querySelector('#overview').hidden")).to be(false)

      write_slides.call("<b>invalid</b>", "<i>another invalid slide</i>")
      wait_for { page.evaluate("document.querySelector('#error').textContent.split('SU0210').length") == 3 }
      expect(page.evaluate("#{root}.textContent.includes('Updated body')")).to be(true)
      File.delete(opened)
      page.at_css("#error button").click
      wait_for { File.exist?(opened) && File.read(opened) == "+1\n#{File.realpath(path)}" }
      write_slides.call(first, *tail)
      wait_for { page.evaluate("location.hash") == "#one" && page.evaluate("document.querySelector('#error').hidden") }
      expect(page.evaluate("window.originalDocument === document")).to be(true)
      page.keyboard.type(:escape)
      page.keyboard.type(:right)
      wait_for { page.evaluate("location.hash") == "#slide-3" }
      named = "<!-- {\"key\":\"named\"} -->\n# Parse\n\n+++ {carry name=add}\n\nSum"
      write_slides.call(named)
      wait_for { page.evaluate("location.hash") == "#named" }
      page.keyboard.type(:right)
      wait_for { page.evaluate("location.hash") == "#named/@add" }
      write_slides.call(named.sub("+++ {carry name=add}", "+++ {carry}\n\nShift\n\n+++ {carry name=add}"))
      wait_for { page.evaluate("Suada.state().step === 3") }
      expect(page.evaluate("location.hash")).to eq("#named/@add")
    ensure
      chrome&.quit
      reader&.close
      writer&.close unless writer&.closed?
      if child && !Process.waitpid(child, Process::WNOHANG)
        Process.kill("KILL", child)
        Process.wait(child)
      end
    end
  end
end
