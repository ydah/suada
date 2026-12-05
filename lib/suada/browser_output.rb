# frozen_string_literal: true

require "webrick"

module Suada
  module BrowserOutput
    def self.pdf(deck, path, target, steps: "last")
      with_page(deck, path, steps, print: true) do |page, width, height|
        page.pdf(path: target, paper_width: width / 96.0, paper_height: height / 96.0,
                 margin_top: 0, margin_right: 0, margin_bottom: 0, margin_left: 0,
                 prefer_css_page_size: true, print_background: true)
      end
    end

    def self.lint(deck, path)
      with_page(deck, path, "all") do |page, _, _|
        page.evaluate(<<~JS)
          Array.from(document.querySelectorAll('.suada-slide')).flatMap(slide => {
            const frame = slide.getBoundingClientRect();
            const issues = [];
            for (const slot of slide.querySelectorAll('[class]')) {
              const name = Array.from(slot.classList).find(c => c.startsWith('slot-') || c === 'suada-mark' || c === 'suada-call');
              if (!name || !slot.getClientRects().length) continue;
              const box = slot.getBoundingClientRect();
              const excess = Math.max(frame.left - box.left, frame.top - box.top,
                box.right - frame.right, box.bottom - frame.bottom);
              if (excess > 1) {
                issues.push(`slide ${Number(slide.dataset.slideIndex) + 1} ('${slide.dataset.slideKey}'), step ${slide.dataset.step}: ${name} overflows by ${Math.ceil(excess)}px`);
              }
            }
            return issues;
          })
        JS
      end
    end

    def self.with_page(deck, path, mode, print: false)
      manifest = Manifest.for(deck)
      width = manifest.fetch(:canvasWidth)
      height = manifest.fetch(:canvasHeight)
      steps = case mode
              when "last" then deck.slides.map { |slide| slide.steps.fetch(-1) }
              when "all" then deck.slides.flat_map(&:steps)
              else raise UsageError, "steps must be last or all"
              end
      parent = File.join(File.dirname(File.expand_path(path)), ".suada", "pdf-work")
      FileUtils.mkdir_p(parent)
      Dir.mktmpdir("print-", parent) do |dir|
        Emitter::Distribution.write(deck, out: dir)
        html = <<~HTML
          <!doctype html>
          <meta charset="utf-8">
          <link rel="stylesheet" href="suada.css">
          <style>
            @page { size: #{width}px #{height}px; margin: 0 }
            html, body { margin: 0; padding: 0 }
            .suada-page { width: #{width}px; height: #{height}px; overflow: hidden; break-after: page; }
            .suada-page:last-child { break-after: auto }
            .suada-page > .suada-slide { position: relative; box-sizing: border-box; width: 100%; height: 100%; }
          </style>
          <body>#{steps.map { |step| %(<div class="suada-page">#{step.html}</div>) }.join}</body>
        HTML
        File.write(File.join(dir, "pdf.html"), html)
        server = WEBrick::HTTPServer.new(BindAddress: "127.0.0.1", Port: 0, DocumentRoot: dir,
                                         AccessLog: [], Logger: WEBrick::Log.new(File::NULL))
        thread = Thread.new { server.start }
        begin
          browser = launch_browser(width, height)
          page = browser.create_page
          page.go_to("http://127.0.0.1:#{server.config.fetch(:Port)}/pdf.html")
          page.command("Emulation.setEmulatedMedia", media: "print") if print
          page.evaluate(<<~JS)
            (async () => {
              await Promise.all([document.fonts.ready, ...Array.from(document.images, img => img.decode())]);
              const {decorate} = await import('./motion.js');
              await Promise.all(Array.from(document.querySelectorAll('.suada-slide'), slide => decorate(slide)));
              return true;
            })()
          JS
          yield page, width, height
        ensure
          browser&.quit
          server.shutdown
          thread.join
        end
      end
    end
    private_class_method :with_page

    def self.launch_browser(width, height)
      begin
        require "ferrum"
      rescue LoadError
        raise UsageError, "install the ferrum gem and Chrome to print or lint a deck"
      end

      begin
        Ferrum::Browser.new(window_size: [width, height])
      rescue Ferrum::BinaryNotFoundError => e
        raise UsageError, "install Chrome for printing and linting: #{e.message}"
      end
    end
    private_class_method :launch_browser
  end
end
