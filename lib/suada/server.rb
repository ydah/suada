# frozen_string_literal: true

require "fileutils"
require "json"
require "tmpdir"
require "shellwords"
require "webrick"
require_relative "watcher"
require_relative "lint"
require_relative "remote_session"
require_relative "stage_session"

module Suada
  class Server
    ASSETS = File.expand_path("assets", __dir__ || raise)
    PREVIEW_ASSETS = %w[preview.html preview.js viewer.js motion.js inspector.js lint.js].map { |name| File.join(ASSETS, name) }.freeze

    # A browser that closes or reloads a window can reset its connections. WEBrick would print a stack trace for each one.
    # Browsers also ask for a favicon on their own.
    class Log < WEBrick::Log
      def error(message)
        case message
        when Errno::ECONNRESET, Errno::ECONNABORTED, "'/favicon.ico' not found." then nil
        when Errno::EINVAL then super unless "#{message}".include?("getpeername")
        else super
        end
      end
    end

    class PreviewState
      def initialize
        @lock = Mutex.new
        @changed = ConditionVariable.new
        @status = { gen: 0, revision: 0, runtime_generation: 0, error: nil }.freeze
      end

      def status
        @lock.synchronize { @status }
      end

      def success(gen, changed = nil, runtime_generation: status.fetch(:runtime_generation))
        update(gen:, error: nil, diagnostics: [], changed:, runtime_generation:)
      end

      def failure(message, diagnostics = [])
        update(error: message, diagnostics:)
      end

      def wait(gen, revision, seconds = 30)
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
        @lock.synchronize do
          while @status[:gen] == gen && (revision.nil? || @status[:revision] == revision)
            remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
            return if @closed || remaining <= 0

            @changed.wait(@lock, remaining)
          end
          @status
        end
      end

      def close
        @lock.synchronize do
          @closed = true
          @changed.broadcast
        end
      end

      private

      def update(**changes)
        @lock.synchronize do
          @status = @status.merge(changes, revision: @status.fetch(:revision) + 1).freeze
          @changed.broadcast
        end
      end
    end

    def self.run(path, mode:, port: 0, open_browser: true, editor: nil, remote: false, edition: nil, **options)
      new(path, mode, editor:, remote:, edition:, **options).run(port, open_browser)
    end

    def initialize(path, mode, editor: nil, remote: false, edition: nil, route: nil, recoverable: false, record_run: false, resume: nil, from: nil, limit: nil, team: false, follow: nil)
      @path = File.expand_path(path)
      @mode = mode
      @remote = mode != :preview && remote
      raise UsageError, "--team and --follow-edition require --remote" if (team || follow) && !@remote

      @team, @follow = team, follow
      @edition = edition
      @options = {route:, recoverable:, record_run: record_run || mode == :rehearse, resume:, from:, limit:}
      @editor = editor
      @runtime_cache = {}
      @pages = {}
      @state = PreviewState.new
    end

    def run(port, open_browser)
      Source.read(@path) unless File.file?(@path) # Report a mistyped path now instead of waiting for the file.
      parent = File.join(File.dirname(@path), ".suada")
      cache = File.join(parent, "#{@mode}-cache")
      [parent, cache].each do |dir|
        raise UsageError, "cache path is a symbolic link: #{dir}" if File.symlink?(dir)
        Dir.mkdir(dir, 0o700) unless File.directory?(dir)
      rescue Errno::EEXIST
        raise UsageError, "cache path is not a directory: #{dir}" unless !File.symlink?(dir) && File.directory?(dir)
      end
      # Each process serves and cleans up only the files it created.
      Dir.mktmpdir("run-", cache) do |dir|
        @cache = dir
        run_session(port || 0, open_browser)
      end
    end

    private

    def run_session(port, open_browser)
      begin
        @http = WEBrick::HTTPServer.new(BindAddress: @remote ? "0.0.0.0" : "127.0.0.1", Port: port, AccessLog: [],
                                        Logger: Log.new($stderr, WEBrick::Log::WARN))
      rescue SystemCallError => e
        raise UsageError, "cannot listen on port #{port}: #{Hint.system(e)}\nchoose another --port or omit it to use a free one"
      end
      worker = nil
      if @mode != :preview
        deck = Suada.compile(@path, edition: @edition)
        if (@team || @follow) && deck.purpose != "stage"
          raise UsageError, "select a stage edition to share the presentation"
        end
        if (name = @follow)
          follow = Suada.compile(@path, edition: name)
          raise UsageError, "--follow-edition requires a public edition" unless follow.purpose == "public"
        end
        if deck.purpose == "stage" || @options.values.any?
          stage = StageSession.new(deck, **@options)
          @stage = stage
          worker = Thread.new { loop { sleep 0.05; stage.snapshot(controller: false) } }
        end
        publish_present(deck)
        @session = RemoteSession.new(@http, @cache, stage: @stage, team: @team, follow:) if @remote
      else
        File.write(File.join(@cache, "index.html"), preview_html(0))
        copy_assets(@cache, %w[viewer.js motion.js preview.js inspector.js lint.js])
        worker = Thread.new { watch_preview }
        @state.wait(0, 0) # First success or build error.
      end
      @http.mount_proc("/") { |request, response| serve(request, response) }
      page = @mode != :preview ? "presenter.html" : ""
      url = "http://127.0.0.1:#{@http.config[:Port]}/#{page}"
      if (session = @session)
        url = session.announce(@http.config.fetch(:Port))
      else
        $stdout.puts(url)
      end
      $stdout.flush
      launch(url) if open_browser
      # WEBrick logs an interrupt as a fatal error and then waits for open requests, so end both cleanly.
      # A trap handler cannot take the lock itself.
      handlers = %w[INT TERM].to_h { |signal| [signal, trap(signal) { Thread.new { @http.shutdown; @state.close } }] }
      @http.start
    ensure
      handlers&.each { |signal, previous| trap(signal, previous || "DEFAULT") }
      worker&.kill&.join
      @http&.shutdown
      @http&.listeners&.each(&:close)
    end

    def watch_preview
      compiler = Pipeline::Session.new(@path, preview: true, edition: @edition)
      diagnostics = [] #: Array[untyped]
      formatter = lambda do |error|
        errors = error.is_a?(BuildErrors) ? error.errors : [error]
        base_dir = File.dirname(@path)
        diagnostics = JSON.parse(Diagnostics.json(errors, base_dir:)).fetch("diagnostics")
        errors.map { |entry| Diagnostics.format(entry, base_dir:) }.join
      end
      Watcher.watch(@path, interval: 0.05, format_error: formatter, on_error: ->(message) { @state.failure(message, diagnostics) }) do
        publish_preview(compiler.compile).inputs + PREVIEW_ASSETS
      rescue BuildError
        raise
      rescue StandardError => e
        raise BuildError.new(kind: :internal, file: @path, message: "preview failed: #{e.message}",
                             help: "fix the cause, then save the deck again; report it at https://github.com/ydah/suada/issues if it persists")
      end
    end

    def publish_preview(rendered)
      next_gen = @state.status.fetch(:gen) + 1
      target = File.join(@cache, "gen-#{next_gen}")
      Emitter::Distribution.write(rendered, out: target, cover: false, pages: false)
      File.write(File.join(target, "index.html"), preview_html(next_gen))
      copy_assets(target, %w[preview.js inspector.js lint.js])
      inspection = { origins: rendered.origins, layouts: rendered.layouts.to_h { |layout| [layout.name, (layout.copy_section || raise).to_html] },
                     traces: rendered.traces, accepts: ACCEPTS, rules: Lint.advice(@path), findings: Lint.source_rows(rendered) }
      File.write(File.join(target, "inspect.json"), JSON.generate(inspection))
      write_notes(rendered, target)
      slide_html = rendered.slides.to_h { |slide| [slide.key, slide.html] }
      manifest = Manifest.for(rendered)
      changed = { slides: slide_html.keys.select { |key| @slide_html&.[](key) != slide_html[key] },
                  css: @css != rendered.css, manifest: @manifest != manifest } #: PreviewState::changes
      changed[:steps] = rendered.step_names unless rendered.step_names.empty?
      changed[:edited] = edited(rendered.slides, changed.fetch(:slides))
      @origins = rendered.origins
      @slides = rendered.slides.to_h { |slide| [slide.key, slide] }
      @slide_html, @css, @manifest = slide_html, rendered.css, manifest
      pages = manifest.fetch(:slides).to_h { |entry| ["/#{entry.fetch(:src)}", slide_html.fetch(entry.fetch(:key))] }
      @pages = @pages.slice(next_gen - 1).merge(next_gen => pages)
      runtime = Watcher.fingerprint(PREVIEW_ASSETS, cache: @runtime_cache)
      runtime_generation = @runtime && runtime != @runtime ? next_gen : @state.status.fetch(:runtime_generation)
      @runtime = runtime
      @state.success(next_gen, changed, runtime_generation:)
      FileUtils.remove_entry_secure(File.join(@cache, "gen-#{next_gen - 2}")) if next_gen > 2
      rendered
    end

    # Moved lines, page totals and footnote numbers alter slides that nobody edited, so new slides win
    # and a removal names none.
    def edited(slides, changed)
      previous = @slides or return []
      added = slides.reject { |slide| previous.key?(slide.key) }
      return added.map { |slide| { key: slide.key, step: 1 } } if added.any?
      return [] if slides.size < previous.size

      content = ->(slide) { slide.steps.map { |step| step.html.gsub(/ data-(?:suada-line|steps)="\d+"/, "") } } #: ^(Renderer::Slide) -> Array[String]
      slides.select { |slide| changed.include?(slide.key) }.filter_map do |slide|
        before, after = content.call(previous.fetch(slide.key)), content.call(slide)
        step = after.each_index.find { |index| after[index] != before[index] }
        { key: slide.key, step: step + 1 } if step
      end
    end

    def publish_present(rendered)
      Emitter::Distribution.write(rendered, out: @cache, cover: false)
      copy_assets(@cache, %w[present.html presenter.html shell.js presenter.js presentation-tools.js presentation-sync.js presentation.css])
      write_notes(rendered, @cache)
      if @stage
        %w[stage.js stage-panel.js].each do |name|
          script = File.read(File.join(ASSETS, name))
          File.write(File.join(@cache, name), Emitter::Static.translate(script, rendered, Emitter::Static::JAPANESE_STAGE))
        end
      end
      %w[present.html presenter.html].each do |name|
        path = File.join(@cache, name)
        html = Emitter::Static.translate(File.read(path), rendered)
        html.sub!("<head>", '<head><link rel="suada-steps" href="steps.json">') unless rendered.step_names.empty?
        if @stage
          html.sub!("<html ", "<html data-stage ")
          html.sub!('id="stage"', 'id="stage" class="blackout"') if name == "present.html"
        end
        File.write(path, html)
      end
    end

    def write_notes(rendered, dir)
      notes = Manifest.notes_json(rendered)
      if @stage
        search = rendered.slides.to_h { |slide| [slide.key, Nokogiri::HTML5.fragment(slide.html).text] }
        notes = JSON.generate(JSON.parse(notes).merge("search" => search))
      end
      File.write(File.join(dir, "notes.json"), notes)
    end

    def copy_assets(dir, files)
      files.each { |name| FileUtils.cp(File.join(ASSETS, name), File.join(dir, name)) }
    end

    def preview_html(gen)
      html = File.read(File.join(ASSETS, "preview.html")).sub("GENERATION", gen.to_s)
      gen.zero? ? html : html.sub("<head>", %(<head><base href="/__suada/gen/#{gen}/">))
    end

    def serve(req, res)
      session = @session
      return session.serve(req, res) if session

      res["Cache-Control"] = "no-store"
      stage = @stage
      if stage && %w[/stage /runs].include?(req.path)
        return res.status = 403 unless req["host"] == "127.0.0.1:#{@http.config[:Port]}"

        return StageTransport.serve(stage, req, res, controller: true)
      end
      case req.path
      when "/__suada/status"
        json(res, @state.status)
      when "/__suada/wait"
        status = @state.wait(Integer(req.query.fetch("gen", "-1")), req.query["rev"]&.then { |v| Integer(v) })
        status ? json(res, status) : res.status = 204
      when "/__suada/source"
        return res.status = 403 unless @mode == :preview && local_post?(req)

        file = req.query["file"]
        if (key = req.query["key"])
          origin = @origins&.find { |row| row.dig("position", "key") == key }
          file = origin&.dig("declaredAt", "file")
          file = nil if file == File.basename(@path)
        end
        # The error panel sends the location of an error on screen. Its deck has no generation of its own.
        reported = @state.status[:diagnostics].to_a.any? { |row| row.dig("span", "file") == file && (row.dig("span", "line") || 1).to_s == req.query["line"] }
        open_source(req.query["line"], res, file, req.query["gen"], reported: !!file && reported)
      when "/__suada/close"
        return res.status = 403 unless @mode != :preview && local_post?(req)

        res.status = 204
        @http.shutdown
      else
        generation = @state.status.fetch(:gen)
        root = @cache
        if @mode == :preview
          if (match = %r{\A/__suada/gen/(\d+)(/.*)\z}.match(req.path))
            gen = Integer(match[1])
            return res.status = 404 unless gen.positive? && [generation, generation - 1].include?(gen)

            if (html = @pages.dig(gen, match[2].to_s))
              res["Content-Type"] = "text/html"
              return res.body = html
            end
            req.script_name = "/__suada/gen/#{gen}"
            req.path_info = match[2]
            root = File.join(@cache, "gen-#{gen}")
          elsif %w[/ /index.html /preview.js /viewer.js /motion.js /inspector.js /lint.js].include?(req.path)
            root = File.join(@cache, "gen-#{generation}") if generation.positive?
          else
            return res.status = 404
          end
        end
        WEBrick::HTTPServlet::FileHandler.new(@http, root, FancyIndexing: false).service(req, res)
      end
    rescue ArgumentError
      res.status = 400
    end

    def local_post?(req)
      req.request_method == "POST" && req["origin"] == "http://127.0.0.1:#{@http.config[:Port]}"
    end

    def open_source(line, res, file = nil, generation = nil, reported: false)
      return res.status = 400 if generation && generation != @state.status.fetch(:gen).to_s
      return res.status = 400 unless line && /\A[1-9]\d{0,8}\z/.match?(line)
      path = @path
      if file
        allowed = @origins&.any? do |row|
          (row.dig("declaredAt", "file") == file && row.dig("declaredAt", "line") == line.to_i) ||
            (row.dig("source", "file") == file && row.dig("source", "lines").include?(line.to_i))
        end
        return res.status = 400 unless reported || (generation && allowed)

        root = File.realpath(File.dirname(@path))
        path = File.realpath(file, root)
        return res.status = 400 unless path.start_with?(root + "/") && File.file?(path)
      end
      return res.status = 400 unless File.foreach(path).each_with_index.any? { |_, i| i + 1 == line.to_i }

      editor = @editor
      command = editor ? [editor] : Shellwords.split(ENV.fetch("EDITOR", ""))
      program = command.shift
      unless program
        res.status = 422
        res.body = "Choose an editor with --editor or set EDITOR."
        return
      end
      args = case File.basename(program)
             when "vscode", "code", "cursor"
               program = "code" if program == "vscode"
               ["--goto", "#{path}:#{line}"]
             when "zed" then ["#{path}:#{line}"]
             when "idea" then ["--line", line, path]
             else ["+#{line}", path]
             end
      Process.detach(Process.spawn(program, *command, *args, out: File::NULL, err: File::NULL))
      res.status = 204
    rescue SystemCallError, ArgumentError
      res.status = 422
      res.body = "Could not open the deck. Check your editor command."
    end

    def json(res, value)
      res["Content-Type"] = "application/json"
      res.body = JSON.generate(value)
    end

    def launch(url)
      command = case RUBY_PLATFORM
                when /darwin/ then ["open", url]
                when /mswin|mingw/ then ["rundll32", "url.dll,FileProtocolHandler", url]
                else ["xdg-open", url]
                end
      Process.detach(Process.spawn(*command, out: File::NULL, err: File::NULL))
    rescue Errno::ENOENT
      $stderr.puts "Open #{url} in your browser."
    end
  end
end
