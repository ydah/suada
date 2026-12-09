# frozen_string_literal: true

require "fileutils"
require "json"
require "tmpdir"
require "shellwords"
require "webrick"
require_relative "watcher"
require_relative "remote_session"

module Suada
  class Server
    ASSETS = File.expand_path("assets", __dir__ || raise)
    PREVIEW_ASSETS = %w[preview.html preview.js viewer.js motion.js].map { |name| File.join(ASSETS, name) }.freeze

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
            return if remaining <= 0

            @changed.wait(@lock, remaining)
          end
          @status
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

    def self.run(path, mode:, port: 0, open_browser: true, editor: nil, remote: false)
      new(path, mode, editor:, remote:).run(port, open_browser)
    end

    def initialize(path, mode, editor: nil, remote: false)
      @path = File.expand_path(path)
      @mode = mode
      @remote = mode == :present && remote
      @editor = editor
      @runtime_cache = {}
      @state = PreviewState.new
    end

    def run(port, open_browser)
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
      @http = WEBrick::HTTPServer.new(BindAddress: @remote ? "0.0.0.0" : "127.0.0.1", Port: port, AccessLog: [],
                                      Logger: WEBrick::Log.new($stderr, WEBrick::Log::WARN))
      worker = nil
      if @mode == :present
        publish_present(Suada.compile(@path))
        @session = RemoteSession.new(@http, @cache) if @remote
      else
        File.write(File.join(@cache, "index.html"), preview_html(0))
        copy_assets(@cache, %w[viewer.js motion.js preview.js])
        worker = Thread.new { watch_preview }
        @state.wait(0, 0) # First success or build error.
      end
      @http.mount_proc("/") { |request, response| serve(request, response) }
      page = @mode == :present ? "presenter.html" : ""
      url = "http://127.0.0.1:#{@http.config[:Port]}/#{page}"
      if (session = @session)
        url = session.announce(@http.config.fetch(:Port))
      else
        $stdout.puts(url)
      end
      $stdout.flush
      launch(url) if open_browser
      @http.start
    ensure
      worker&.kill&.join
      @http&.shutdown
      @http&.listeners&.each(&:close)
    end

    def watch_preview
      compiler = Pipeline::Session.new(@path, preview: true)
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
      Emitter::Distribution.write(rendered, out: target, cover: false)
      File.write(File.join(target, "index.html"), preview_html(next_gen))
      copy_assets(target, %w[preview.js])
      write_notes(rendered, target)
      slide_html = rendered.slides.to_h { |slide| [slide.key, slide.html] }
      manifest = Manifest.for(rendered)
      changed = { slides: slide_html.keys.select { |key| @slide_html&.[](key) != slide_html[key] },
                  css: @css != rendered.css, manifest: @manifest != manifest } #: PreviewState::changes
      @slide_html, @css, @manifest = slide_html, rendered.css, manifest
      runtime = Watcher.fingerprint(PREVIEW_ASSETS, cache: @runtime_cache)
      runtime_generation = @runtime && runtime != @runtime ? next_gen : @state.status.fetch(:runtime_generation)
      @runtime = runtime
      @state.success(next_gen, changed, runtime_generation:)
      FileUtils.remove_entry_secure(File.join(@cache, "gen-#{next_gen - 2}")) if next_gen > 2
      rendered
    end

    def publish_present(rendered)
      Emitter::Distribution.write(rendered, out: @cache, cover: false)
      copy_assets(@cache, %w[present.html presenter.html shell.js presenter.js presentation-tools.js presentation-sync.js presentation.css])
      write_notes(rendered, @cache)
    end

    def write_notes(rendered, dir)
      File.write(File.join(dir, "notes.json"), Manifest.notes_json(rendered))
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
      case req.path
      when "/__suada/status"
        json(res, @state.status)
      when "/__suada/wait"
        status = @state.wait(Integer(req.query.fetch("gen", "-1")), req.query["rev"]&.then { |v| Integer(v) })
        status ? json(res, status) : res.status = 204
      when "/__suada/source"
        return res.status = 403 unless @mode == :preview && local_post?(req)

        open_source(req.query["line"], res)
      when "/__suada/close"
        return res.status = 403 unless @mode == :present && local_post?(req)

        res.status = 204
        @http.shutdown
      else
        generation = @state.status.fetch(:gen)
        root = @cache
        if @mode == :preview
          if (match = %r{\A/__suada/gen/(\d+)(/.*)\z}.match(req.path))
            gen = Integer(match[1])
            return res.status = 404 unless gen.positive? && [generation, generation - 1].include?(gen)

            req.script_name = "/__suada/gen/#{gen}"
            req.path_info = match[2]
            root = File.join(@cache, "gen-#{gen}")
          elsif %w[/ /index.html /preview.js /viewer.js /motion.js].include?(req.path)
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

    def open_source(line, res)
      return res.status = 400 unless line && /\A[1-9]\d{0,8}\z/.match?(line)
      return res.status = 400 unless File.foreach(@path).each_with_index.any? { |_, i| i + 1 == line.to_i }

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
               ["--goto", "#{@path}:#{line}"]
             when "zed" then ["#{@path}:#{line}"]
             when "idea" then ["--line", line, @path]
             else ["+#{line}", @path]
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
      warn "Open #{url} in your browser."
    end
  end
end
