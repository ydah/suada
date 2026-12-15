# frozen_string_literal: true

require_relative "browser_output"

module Suada
  module PluginTest
    def self.run(deck)
      raise UsageError, "enable a plugin in the test deck" if deck.plugins.names.empty?

      %w[html single-file static reduced].each { |output| deck.plugins.ensure_support!(output) }
      manifest = Manifest.for(deck)
      checks = {} #: Hash[String, bool]
      script = File.read(File.join(__dir__ || raise, "assets", "offline.js"))
      BrowserOutput.with_distribution(deck, manifest.fetch(:canvasWidth), manifest.fetch(:canvasHeight)) do |page, url, single|
        { "normal" => url, "reduced" => url, "single-file" => single }.each do |mode, target|
          page.command("Emulation.setEmulatedMedia", features: [{ name: "prefers-reduced-motion", value: mode == "reduced" ? "reduce" : "no-preference" }])
          page.go_to(target)
          visits = BrowserOutput.selected_steps(deck, "all")
          visits << visits.fetch(0)
          checks[mode] = visits.all? do |slide, step|
            page.evaluate(script, slide.index, step.number, slide.key).fetch("errors").empty?
          end
        end
      end
      BrowserOutput.with_page(deck, deck.path, "all", print: true) do |page, _, _|
        steps = BrowserOutput.selected_steps(deck, "all").map { |slide, step| [slide.key, step.number] }
        checks["static"] = page.evaluate(<<~JS, steps)
          steps => {
            const pages = [...document.querySelectorAll(".suada-page > .suada-slide")];
            const visible = element => element.checkVisibility({checkOpacity: true, checkVisibilityCSS: true});
            return pages.length === steps.length && pages.every((page, index) => {
              const [key, step] = steps[index];
              if (page.dataset.slideKey !== key || Number(page.dataset.step) !== step || !visible(page)) return false;
              if (page.querySelector("audio,video")) return false;
              for (const image of page.querySelectorAll("img")) {
                if (!image.naturalWidth || !image.width || !image.height || !visible(image)) return false;
              }
              return [...page.querySelectorAll('[class*="slot-"]')].every(slot => {
                if (!slot.textContent.trim()) return true;
                const walker = document.createTreeWalker(slot, NodeFilter.SHOW_TEXT);
                while (walker.nextNode()) {
                  const text = walker.currentNode;
                  if (text.data.trim() && visible(text.parentElement)) return true;
                }
                return false;
              });
            });
          }
        JS
      end
      { version: "suada.plugin-test/1", versions: deck.plugins.versions, checks: }
    end
  end
end
