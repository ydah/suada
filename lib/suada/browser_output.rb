# frozen_string_literal: true

require "webrick"
require "tempfile"
require "zlib"
require_relative "output_lock"

module Suada
  module BrowserOutput
    IEND_SIZE = 12
    MARK_SIZE = 88

    def self.pdf(deck, path, target, steps: "last", notes: false)
      with_page(deck, path, steps, print: true, notes:) do |page, width, height|
        save_file(target) do |temp|
          page.pdf(path: temp, paper_width: width / 96.0, paper_height: height / 96.0,
                   margin_top: 0, margin_right: 0, margin_bottom: 0, margin_left: 0,
                   prefer_css_page_size: true, print_background: true,
                   generateTaggedPDF: true, generateDocumentOutline: true)
          mark_private_pdf(temp) if notes
        end
      end
    end

    def self.save_file(target)
      FileUtils.mkdir_p(File.dirname(target))
      Tempfile.create([".suada-", File.extname(target)], File.dirname(target)) do |file|
        file.close
        yield file.path
        File.chmod(0o666 & ~File.umask, file.path)
        File.rename(file.path, target)
      end
    rescue SystemCallError => e
      raise BuildError.new(kind: :asset, message: Hint.system(e), file: target, help: "choose a writable output file")
    end

    # The WebP limit. Chrome also corrupts captures somewhat above it.
    MAX_SIDE = 16_383

    def self.check_scale(deck, scale)
      manifest = Manifest.for(deck)
      largest = (MAX_SIDE / [manifest.fetch(:canvasWidth), manifest.fetch(:canvasHeight)].max).clamp(1..)
      raise UsageError, "--scale must be between 1 and #{largest} for this canvas" unless scale.between?(1, largest)
    end

    def self.each_image(deck, path, steps: "last", format: "png", scale: 1, quick: false, finish: nil)
      check_scale(deck, scale)
      with_page(deck, path, steps) do |page, width, height|
        selected_steps(deck, steps).each_with_index do |(slide, step), index|
          clip = { x: 0, y: index * height, width:, height:, scale: }
          image = page.command("Page.captureScreenshot", format:, clip:, captureBeyondViewport: true, optimizeForSpeed: quick).fetch("data")
          yield slide, step, image.unpack1("m0") || raise("empty screenshot"), page, index
        end
        finish&.call(page)
      end
    end

    def self.changed_pixels(deck, frames)
      with_captures(deck, frames) do |page, images|
        pixel_difference(page, images)
      end
    end

    def self.pixel_difference(page, images)
      page.evaluate(<<~JS, images)
        async images => {
          const [a, b] = await Promise.all(images.map(async data => {
            const img = new Image();
            img.src = "data:image/png;base64," + data;
            await img.decode();
            const ctx = new OffscreenCanvas(img.width, img.height).getContext("2d");
            ctx.drawImage(img, 0, 0);
            return new Uint32Array(ctx.getImageData(0, 0, img.width, img.height).data.buffer);
          }));
          let count = 0;
          for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) count++;
          return count;
        }
      JS
    end

    def self.step_png(deck, slide, step)
      with_captures(deck, [[slide, step]]) { |_, images| images.fetch(0) }
    end

    def self.with_captures(deck, frames)
      manifest = Manifest.for(deck)
      if manifest.fetch(:canvasWidth) * manifest.fetch(:canvasHeight) > 16_777_216
        raise UsageError, "MCP step captures support canvases up to 16 megapixels"
      end
      Dir.mktmpdir("suada-step-") do |dir|
        Emitter::Distribution.write(deck, out: dir, cover: false)
        render_page(deck, dir, frames) do |page, width, height|
          images = frames.each_index.map do |i|
            clip = { x: 0, y: i * height, width:, height:, scale: 1 }
            page.command("Page.captureScreenshot", format: "png", clip:, captureBeyondViewport: true).fetch("data")
          end
          yield page, images
        end
      end
    end

    def self.images(deck, path, target, steps:, format:, scale: 1)
      raise UsageError, "image output must be a directory" if File.symlink?(target) || (File.exist?(target) && !File.directory?(target))

      FileUtils.mkdir_p(target)
      Dir.mktmpdir(".suada-images-", File.dirname(File.expand_path(target))) do |stage|
        each_image(deck, path, steps:, format:, scale:) do |slide, step, bytes|
          name = Kernel.format("slide-%03d-step-%03d.%s", slide.number, step.number, format)
          File.binwrite(File.join(stage, name), bytes)
        end
        marker = ".suada-#{format}-images"
        OutputLock.synchronize(target) do
          manifest = File.join(target, marker)
          if File.symlink?(manifest) || (File.exist?(manifest) && !File.file?(manifest))
            raise UsageError, "invalid image manifest: #{manifest}"
          end
          old = File.file?(manifest) ? File.readlines(manifest, chomp: true) : [] #: Array[String]
          unless old.all? { |name| name.match?(/\Aslide-\d+-step-\d+\.#{Regexp.escape(format)}\z/) }
            raise UsageError, "invalid image manifest: #{manifest}"
          end
          names = Dir.children(stage).sort
          conflict = (names - old).find { |name| File.exist?(File.join(target, name)) || File.symlink?(File.join(target, name)) }
          raise UsageError, "image output already exists: #{conflict}" if conflict
          if old.any? { |name| File.directory?(File.join(target, name)) || File.symlink?(File.join(target, name)) }
            raise UsageError, "an exported image was replaced by a directory or symbolic link"
          end
          names.each { |name| File.rename(File.join(stage, name), File.join(target, name)) }
          (old - names).each { |name| FileUtils.rm_f(File.join(target, name)) }
          save_file(manifest) { |temp| File.write(temp, names.join("\n") + "\n") }
        end
      end
    end

    def self.handout(deck, path, target, steps: "last", notes: false)
      ext = File.extname(target).downcase
      raise UsageError, "handout requires an .html or .pdf file" unless %w[.html .pdf].include?(ext)

      thumbnails = [] #: Array[String]
      frames = [] #: Array[[Renderer::Slide, Renderer::Step]]
      finish = lambda do |page|
        html = Emitter::Static.handout(deck, thumbnails:, frames:, notes:)
        next Emitter::Static.save(target, html) if ext == ".html"

        page.command("Page.setDocumentContent", frameId: page.main_frame.id, html:)
        page.evaluate("Promise.all(Array.from(document.images, img => img.decode())).then(() => true)")
        save_file(target) do |temp|
          page.pdf(path: temp, format: :A4, prefer_css_page_size: true, print_background: true,
                   generateTaggedPDF: true, generateDocumentOutline: true)
          mark_private_pdf(temp) if notes
        end
      end
      # Print with the same Chrome, because starting another takes longer than printing. Chrome compresses the images again in a PDF.
      each_image(deck, path, steps:, quick: ext == ".pdf", finish:) do |slide, step, bytes|
        frames << [slide, step]
        thumbnails << "data:image/png;base64,#{[bytes].pack("m0")}"
      end
    end

    def self.mark_private_pdf(path)
      File.open(path, "r+b") do |file|
        start = [file.size - 128, 0].max
        file.seek(start)
        tail = file.read.to_s
        marker = tail.rindex("%%EOF") || raise("PDF end marker not found")
        file.seek(start + marker)
        file.write("% #{Manifest::PRIVATE_NOTES_MARKER}\n#{tail.byteslice(marker..)}")
      end
    end
    private_class_method :mark_private_pdf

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

    def self.selected_steps(deck, mode)
      raise UsageError, "steps must be last, all or keyframes" unless %w[last all keyframes].include?(mode)

      deck.slides.flat_map do |slide|
        steps = mode == "last" ? [slide.steps.fetch(-1)] : slide.steps
        if mode == "keyframes"
          numbers = deck.keyframes.fetch(slide.key, [])
          steps = steps.select { |step| step == steps.last || numbers.include?(step.number) }
        end
        steps.map { |step| [slide, step] }
      end
    end

    def self.notes_for(deck, slide, step)
      return slide.notes unless deck.settings[:notes] == "step"

      slide.speaker_notes.select { |note| note.step == 1 || note.step == step.number }.map(&:text).join("\n\n")
    end

    def self.with_page(deck, _path, mode, print: false, notes: false)
      Dir.mktmpdir("suada-export-") do |dir|
        Emitter::Distribution.write(deck, out: dir, cover: false)
        render_page(deck, dir, selected_steps(deck, mode), print:, notes:) do |page, width, height|
          yield page, width, height
        end
      end
    end

    def self.cover(deck, stage, previous)
      slide = deck.slides.first
      return false unless slide

      frames = [[slide, slide.steps.fetch(0)]] #: Array[[Renderer::Slide, Renderer::Step]]
      # A build repeats the cover unless its slide or the stylesheet changed. Asset names contain their digests.
      key = JSON.generate([VERSION, print_html(deck, Manifest.for(deck), frames, print: false, notes: false), deck.css])
      saved_key, png = @cover
      png = saved_cover(previous, key) || draw_cover(deck, stage, frames, key) unless saved_key == key
      return false unless png

      @cover = [key, png]
      File.binwrite(File.join(stage, "og.png"), png)
      true
    rescue SystemCallError
      false
    end

    # Loading Ferrum takes a quarter of a small build, so do it only for a new cover.
    def self.draw_cover(deck, stage, frames, key)
      begin
        require "ferrum"
      rescue LoadError
        return
      end
      return unless ENV["BROWSER_PATH"] || Ferrum::Browser::Options::Chrome.options.detect_path

      mark_cover(render_page(deck, stage, frames) do |page, width, height|
        page.screenshot(format: "png", encoding: :binary, area: { x: 0, y: 0, width:, height: })
      end, key)
    rescue Ferrum::Error, SystemCallError, UsageError
      nil
    end

    # Stores a digest of the cover and its source in a PNG text chunk before the final IEND chunk.
    def self.mark_cover(png, key)
      chunk = "tEXtsuada-cover\0#{Digest::SHA256.hexdigest(key.b + png)}".b
      png.byteslice(0...-IEND_SIZE).to_s + [chunk.bytesize - 4].pack("N") + chunk + [Zlib.crc32(chunk)].pack("N") + png.byteslice(-IEND_SIZE..).to_s
    end

    def self.saved_cover(file, key)
      return unless File.file?(file) && !File.symlink?(file)

      marked = File.binread(file)
      return if marked.bytesize <= MARK_SIZE + IEND_SIZE

      png = marked.byteslice(0...-(MARK_SIZE + IEND_SIZE)).to_s + marked.byteslice(-IEND_SIZE..).to_s
      marked if mark_cover(png, key) == marked
    end

    def self.render_page(deck, dir, frames, print: false, notes: false)
      manifest = Manifest.for(deck)
      width = manifest.fetch(:canvasWidth)
      height = manifest.fetch(:canvasHeight)
      level = manifest.fetch(:sections).empty? ? 1 : 2
      html = print_html(deck, manifest, frames, print:, notes:)
      open_page(dir, html, width, height) do |page|
        if print
          page.command("Emulation.setEmulatedMedia", media: "print")
          page.evaluate(<<~JS, level)
            level => document.querySelectorAll('.suada-slide :is(h1,h2,h3,h4,h5,h6)').forEach(heading => {
              if (heading.matches('.slot-title') || heading.querySelector('.slot-title')) {
                // The bookmark already says this title, so assistive technology would read it twice.
                const bookmark = heading.closest('.suada-page').querySelector('.suada-pdf-outline > :is(h1,h2):last-child');
                const text = node => node.textContent.trim().replace(/\\s+/g, ' ');
                if (bookmark && text(bookmark) === text(heading) && !heading.querySelector('a[href]')) heading.setAttribute('aria-hidden', 'true');
                else heading.setAttribute('role', 'paragraph');
              } else {
                heading.setAttribute('aria-level', Math.min(6, level + Number(heading.tagName.slice(1))));
              }
            })
          JS
        end
        page.evaluate(<<~JS)
          (async () => {
            await Promise.all([document.fonts.ready, ...Array.from(document.images, img => img.decode())]);
            const {decorate} = await import('./motion.js');
            await Promise.all(Array.from(document.querySelectorAll('.suada-slide'), slide => decorate(slide)));
            return true;
          })()
        JS
        yield page, width, height
      end
    end

    def self.print_html(deck, manifest, frames, print:, notes:)
      width = manifest.fetch(:canvasWidth)
      height = manifest.fetch(:canvasHeight)
      sections = manifest.fetch(:sections)
      previous = nil #: Integer?
      anchors = print ? Emitter::Static.anchors(deck, frames) : Edition::EMPTY
      pages = frames.map do |slide, step|
        heading = +""
        if print && previous != slide.index
          section = sections.find { |entry| entry.fetch("start") == slide.index }
          heading << %(<h1>#{CGI.escapeHTML(section.fetch("name"))}</h1>) if section
          level = sections.empty? ? 1 : 2
          heading << %(<h#{level}>#{CGI.escapeHTML(slide.title.empty? ? slide.key : slide.title)}</h#{level}>)
        end
        previous = slide.index
        html = step.html
        if html.include?("<video") || html.include?("<audio")
          fragment = Nokogiri::HTML5.fragment(html)
          fragment.css("audio,video").each do |media|
            poster = media["poster"] || media["data-poster"]
            image = %(<img alt="" src="#{CGI.escapeHTML(poster)}" style="max-width:100%;max-height:75vh">) if poster
            description = CGI.escapeHTML(media["aria-label"].to_s)
            media.replace("<figure>#{image}<figcaption>#{description}</figcaption></figure>")
          end
          html = fragment.to_html
        end
        page = %(<div class="suada-page"><div class="suada-pdf-outline">#{anchors[[slide.key, step.number]]}#{heading}</div>#{html}</div>)
        note = notes_for(deck, slide, step) if notes
        if note && !note.empty?
          page << %(<div class="suada-note-page"><strong>#{CGI.escapeHTML(slide.title)} · Step #{step.number}</strong><p>#{CGI.escapeHTML(note)}</p></div>)
        end
        page
      end
      <<~HTML
        <!doctype html><html lang="#{CGI.escapeHTML(manifest.fetch(:lang))}"><head>
        <meta charset="utf-8"><title>#{CGI.escapeHTML(manifest.fetch(:title))}</title>
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; media-src 'self'; font-src 'self'; base-uri 'none'; form-action 'none'">
        <link rel="stylesheet" href="suada.css">
        <style>
          @page { size: #{width}px #{height}px; margin: 0 }
          html, body { margin: 0; padding: 0 }
          .suada-page { position: relative; width: #{width}px; height: #{height}px; overflow: hidden; break-after: page;
            background: #18191b; color: white; font: 1rem system-ui; print-color-adjust: exact; }
          .suada-page > .suada-slide { position: absolute; inset: 0; }
          .suada-pdf-outline { position: absolute; top: 0; left: 0; font: 1px/1 sans-serif }
          .suada-pdf-outline span { display: block; height: 1px }
          .suada-note-page { box-sizing: border-box; padding: 4%; white-space: pre-wrap; overflow-wrap: anywhere; font: 24px/1.4 system-ui; break-after: page; }
          body > :last-child { break-after: auto }
        </style></head><body>#{pages.join}</body></html>
      HTML
    end

    def self.with_distribution(deck, width, height)
      Dir.mktmpdir("suada-offline-") do |dir|
        Emitter::Distribution.write(deck, out: dir, cover: false)
        single = File.join(dir, "single.html")
        Emitter::Static.single_file(deck, single)
        url = "file://" + File.realpath(single).split("/").map { |part| URI.encode_uri_component(part) }.join("/")
        open_page(dir, "", width, height, single: url) do |page|
          page.command("Network.setCacheDisabled", cacheDisabled: true)
          yield page, URI.join(page.evaluate("location.href").to_s, "index.html").to_s, url
        end
      end
    end

    def self.open_page(dir, html, width, height, single: nil)
      Tempfile.create(["suada-export-", ".html"], dir) do |file|
        file.write(html)
        file.close
        started = Thread::Queue.new
        server = WEBrick::HTTPServer.new(BindAddress: "127.0.0.1", Port: 0, DocumentRoot: dir, StartCallback: -> { started << true },
                                         AccessLog: [], Logger: WEBrick::Log.new(File::NULL))
        thread = Thread.new { server.start }
        # A shutdown before the start has no effect, and the join below would never return.
        started.pop
        begin
          authority = "127.0.0.1:#{server.config.fetch(:Port)}"
          origin = "http://#{authority}/"
          browser = launch_browser(width, height, local_authority: authority)
          begin
            page = browser.create_page
            page.network.intercept
            page.on(:request) { |req| req.url == single || req.url.start_with?(origin, "data:", "blob:") ? req.continue : req.abort }
            page.go_to(origin + File.basename(file.path))
            page.command("Emulation.setDeviceMetricsOverride", width:, height:, deviceScaleFactor: 1, mobile: false)
            yield page
          rescue Ferrum::TimeoutError => e
            raise ToolError, "Chrome did not respond in time. Close other programs or set FERRUM_DEFAULT_TIMEOUT=60, then try again. #{e.message}"
          rescue Ferrum::DeadBrowserError
            raise ToolError, "Chrome closed before the command finished. Run the command again. If Chrome keeps closing, close other programs to free memory."
          end
        ensure
          browser&.quit
          server.shutdown
          thread.join
        end
      end
    end
    private_class_method :with_captures, :render_page, :print_html, :open_page, :mark_cover, :saved_cover, :draw_cover

    def self.launch_browser(width, height, local_authority: nil)
      begin
        require "ferrum"
      rescue LoadError
        raise ToolError.gems("this command", "ferrum")
      end

      begin
        bypass = ["<-loopback>", local_authority].compact.join(";")
        options = { "proxy-server" => "http://127.0.0.1:0", "proxy-bypass-list" => bypass,
                    "host-resolver-rules" => "MAP * ~NOTFOUND, EXCLUDE 127.0.0.1",
                    # A screenshot waits for several frames. Produce them without waiting for the display.
                    "disable-frame-rate-limit" => nil, "disable-gpu-vsync" => nil }
        # Ferrum gives up after 10 and 5 seconds, which is too soon on a busy computer.
        limit = ENV.fetch("FERRUM_PROCESS_TIMEOUT", 60).to_i
        # Chrome sometimes hangs while it starts. Waiting longer does not help, but a second start does.
        waits = [[limit, 20].min, limit]
        begin
          Ferrum::Browser.new(window_size: [width, height], browser_options: options,
                              process_timeout: waits.shift, timeout: ENV.fetch("FERRUM_DEFAULT_TIMEOUT", 30).to_f)
        rescue Ferrum::ProcessTimeoutError
          waits.empty? ? raise : retry
        end
      rescue Ferrum::BinaryNotFoundError
        raise ToolError, "this command needs Chrome or Chromium\ninstall it, or set BROWSER_PATH to its program file"
      rescue Ferrum::ProcessTimeoutError, Ferrum::TimeoutError, SystemCallError => e
        reason = e.is_a?(SystemCallError) ? Hint.system(e) : e.message
        raise ToolError, "could not start Chrome. Check BROWSER_PATH, run suada doctor or set FERRUM_PROCESS_TIMEOUT=120 and FERRUM_DEFAULT_TIMEOUT=60 on a busy computer. #{reason}"
      end
    end
  end
end
