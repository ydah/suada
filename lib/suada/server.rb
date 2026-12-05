# frozen_string_literal: true

require "fileutils"
require "json"
require "tmpdir"
require "webrick"
require_relative "watcher"

module Suada
  class Server
    ASSETS = File.expand_path("assets", __dir__ || raise)
    class PreviewState
      def initialize
        @lock = Mutex.new
        @changed = ConditionVariable.new
        @status = { gen: 0, revision: 0, error: nil }.freeze
      end

      def status
        @lock.synchronize { @status }
      end

      def success(gen)
        update(gen:, error: nil)
      end

      def failure(message)
        update(error: message)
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

    def self.run(path, mode:, port: 0, open_browser: true)
      new(path, mode).run(port, open_browser)
    end

    def initialize(path, mode)
      @path = File.expand_path(path)
      @mode = mode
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
      @http = WEBrick::HTTPServer.new(BindAddress: "127.0.0.1", Port: port, AccessLog: [],
                                      Logger: WEBrick::Log.new($stderr, WEBrick::Log::WARN))
      worker = nil
      if @mode == :present
        publish_present(Suada.compile(@path))
      else
        File.write(File.join(@cache, "index.html"), preview_html(0))
        copy_assets(@cache, %w[viewer.js motion.js preview.js])
        worker = Thread.new { Watcher.watch(@path, on_error: @state.method(:failure)) { publish_preview(Suada.compile(@path)) } }
        @state.wait(0, 0) # First success or build error.
      end
      @http.mount_proc("/") { |request, response| serve(request, response) }
      page = @mode == :present ? "presenter.html" : ""
      url = "http://127.0.0.1:#{@http.config[:Port]}/#{page}"
      $stdout.puts(url)
      $stdout.flush
      launch(url) if open_browser
      @http.start
    ensure
      worker&.kill&.join
      @http&.shutdown
      @http&.listeners&.each(&:close)
    end

    def publish_preview(rendered)
      next_gen = @state.status.fetch(:gen) + 1
      target = File.join(@cache, "gen-#{next_gen}")
      Emitter::Distribution.write(rendered, out: target)
      File.write(File.join(target, "index.html"), preview_html(next_gen))
      copy_assets(target, %w[preview.js])
      write_notes(rendered, target)
      @state.success(next_gen)
      FileUtils.remove_entry_secure(File.join(@cache, "gen-#{next_gen - 2}")) if next_gen > 2
      rendered
    end

    def publish_present(rendered)
      Emitter::Distribution.write(rendered, out: @cache)
      copy_assets(@cache, %w[present.html presenter.html shell.js presenter.js])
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
      res["Cache-Control"] = "no-store"
      case req.path
      when "/__suada/status"
        json(res, @state.status)
      when "/__suada/wait"
        status = @state.wait(Integer(req.query.fetch("gen", "-1")), req.query["rev"]&.then { |v| Integer(v) })
        status ? json(res, status) : res.status = 204
      when "/__suada/close"
        return res.status = 403 unless @mode == :present && req.request_method == "POST" &&
                                       req["origin"] == "http://127.0.0.1:#{@http.config[:Port]}"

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
