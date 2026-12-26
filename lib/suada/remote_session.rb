# frozen_string_literal: true

require "json"
require "securerandom"
require "socket"
require "rqrcode_core"
require "webrick"
require_relative "stage_transport"

module Suada
  class RemoteSession
    PRIVATE_FILES = %w[notes.json presenter.html presenter.js].freeze
    PUBLIC_FILES = %w[present.html manifest.json suada.css motion.js viewer.js shell.js presentation-tools.js presentation-sync.js presentation.css steps.json stage.js stage-panel.js].freeze
    MAX_BYTES = 131_072

    def initialize(http, dir, stage: nil, team: false, follow: nil)
      @stage = stage
      @http, @dir = http, dir
      @controller = SecureRandom.urlsafe_base64(24)
      @viewer = SecureRandom.urlsafe_base64(24)
      if team || follow
        raise UsageError, "choose a stage edition" unless stage
        if follow
          raise UsageError, "choose a public edition for followers" unless follow.purpose == "public"

          @follower = SecureRandom.urlsafe_base64(24)
          @public = File.join(dir, "follow")
          Emitter::Distribution.write(follow, out: @public, cover: false, reader: true)
          @public_files = Dir.glob("**/*", base: @public).select { |file| File.file?(File.join(@public, file)) }.to_set
        end
        if team
          @co = SecureRandom.urlsafe_base64(24)
          @timekeeper = SecureRandom.urlsafe_base64(24)
        end
        stage.share(team, follow)
      end
      @files = (PUBLIC_FILES + Dir.glob("{assets,slides}/*", base: dir)).to_set
      @lock = Mutex.new
      @changed = ConditionVariable.new
      @event = JSON.generate(type: "ready")
      @revision = 0
      @ended = false
    end

    def links(origin)
      urls = { controller: "#{origin}/r/#{@controller}/presenter.html", viewer: "#{origin}/r/#{@viewer}/present.html" } #: Hash[Symbol, String]
      urls[:copresenter] = "#{origin}/r/#{@co}/presenter.html" if @co
      urls[:timekeeper] = "#{origin}/r/#{@timekeeper}/timekeeper.html" if @timekeeper
      urls[:follow] = "#{origin}/r/#{@follower}/index.html" if @follower
      urls
    end

    def announce(port)
      addresses = Socket.ip_address_list.select { |address| address.ipv4? && !address.ipv4_loopback? }
      host = (addresses.find(&:ipv4_private?) || addresses.first)&.ip_address || "127.0.0.1"
      urls = links("http://#{host}:#{port}")
      urls.each do |role, url|
        $stdout.puts "#{role.capitalize}: #{url}"
        modules = RQRCodeCore::QRCode.new(url, level: :m).modules
        white = [false] * (modules.size + 8)
        margin = [false] * 4
        rows = ([white] * 4) + modules.map { |row| margin + row + margin } + ([white] * 4)
        rows.each_slice(2) do |pair|
          top, lower = pair.fetch(0), pair.fetch(1, white)
          pixels = top.each_index.map { |i| [" ", "▄", "▀", "█"][(top[i] ? 2 : 0) + (lower[i] ? 1 : 0)] }
          $stdout.puts "\e[30;47m#{pixels.join}\e[0m"
        end
      end
      urls.fetch(:controller)
    end

    def serve(req, res)
      res["Cache-Control"] = "no-store"
      res["Referrer-Policy"] = "no-referrer"
      res["X-Content-Type-Options"] = "nosniff"
      res["X-Frame-Options"] = "DENY"
      match = %r{\A/r/([A-Za-z0-9_-]+)/(.+)\z}.match(req.path)
      return res.status = 403 unless match

      token, path = match[1], match[2]
      controller = token == @controller || token == @co
      seat = token == @co ? "copresenter" : "controller"
      stage = @stage
      return timekeeper(stage, path, req, res) if stage && token == @timekeeper
      return follower(stage, path, req, res) if stage && token == @follower
      return res.status = 403 unless controller || token == @viewer

      if stage
        return StageTransport.serve(stage, req, res, controller:, seat:) if %w[stage runs].include?(path)
        return res.status = 403 if %w[state events].include?(path)
      end
      if %w[state close].include?(path)
        return res.status = 403 unless token == @controller && req.request_method == "POST" && req["origin"] == "http://#{req["host"]}"

        return command(path, req, res)
      end
      return res.status = 405 unless %w[GET HEAD].include?(req.request_method)
      if path == "events"
        res.content_type = "text/event-stream"
        res.chunked = true
        res.body = method(:stream)
        return
      end
      if PRIVATE_FILES.include?(path)
        return res.status = 403 unless controller
      elsif !@files.include?(path)
        return res.status = 404
      end
      if %w[presenter.html present.html].include?(path)
        role = path == "presenter.html" ? seat : "viewer"
        audience = role != "viewer" ? %( data-audience="../#{@viewer}/present.html") : ""
        res.content_type = "text/html; charset=utf-8"
        res.body = File.read(File.join(@dir, path)).sub("<html ", %(<html data-session="#{role}"#{audience} ))
      else
        WEBrick::HTTPServlet::DefaultFileHandler.new(@http, File.join(@dir, path)).service(req, res)
      end
    end

    private

    def timekeeper(stage, path, req, res)
      if req.request_method == "GET" && path == "timekeeper.html"
        res.content_type = "text/html; charset=utf-8"
        res.body = Emitter::Static.translate(File.read(File.join(__dir__ || raise, "assets", "timekeeper.html")), stage.deck, Emitter::Static::JAPANESE_TIMEKEEPER)
      elsif req.request_method == "GET" && path == "timing"
        res.content_type = "application/json"
        res.body = JSON.generate(stage.timing)
      elsif req.request_method == "POST" && req["origin"] == "http://#{req["host"]}" && %w[wrap hold clear].include?(path)
        stage.timing(path)
        res.status = 204
      else
        res.status = 403
      end
    end

    def follower(stage, path, req, res)
      return res.status = 403 unless req.request_method == "GET"

      if path == "position"
        res.content_type = "application/json"
        res.body = JSON.generate(stage.shared_position)
      elsif path == "index.html"
        res.content_type = "text/html; charset=utf-8"
        html = File.read(File.join(@public, path))
        script = File.read(File.join(__dir__ || raise, "assets", "follow.js"))
        res.body = html.sub(%r{<script type="module">.*?</script>}m) { %(<script type="module">#{script}</script>) }
      elsif @public_files.include?(path)
        WEBrick::HTTPServlet::DefaultFileHandler.new(@http, File.join(@public, path)).service(req, res)
      else
        res.status = 403
      end
    end

    def command(path, req, res)
      if path == "close"
        publish(JSON.generate(type: "end"), ended: true)
        @http.shutdown
      else
        return res.status = 415 unless req["content-type"] == "application/json"
        return res.status = 413 if req["content-length"].to_i > MAX_BYTES

        body = +""
        req.body do |chunk|
          return res.status = 413 if body.bytesize + chunk.bytesize > MAX_BYTES

          body << chunk
        end
        state = JSON.parse(body)
        return res.status = 400 unless valid_state?(state)

        publish(JSON.generate(state), order: state.values_at("revision", "sender"))
      end
      res.status = 204
    rescue JSON::ParserError
      res.status = 400
    end

    def valid_state?(state)
      return false unless state.is_a?(Hash) && state.keys.sort == %w[direction key overlay revision sender step timer type]
      return false unless state["type"] == "state" && state["key"].is_a?(String) && state["step"].is_a?(Integer) && state["step"].positive?
      return false unless state["sender"].is_a?(String) && state["revision"].is_a?(Integer) && [-1, 0, 1].include?(state["direction"])

      timer, overlay = state.values_at("timer", "overlay")
      return false unless timer.is_a?(Hash) && timer.keys.sort == %w[elapsed sections since] && timer["elapsed"].is_a?(Numeric)
      return false unless (timer["since"].nil? || timer["since"].is_a?(Numeric)) && timer["sections"].is_a?(Hash) && timer["sections"].values.all?(Numeric)
      return false unless overlay.is_a?(Hash) && overlay.except("zoom").keys.sort == %w[black laser strokes] && [true, false].include?(overlay["black"])
      return false unless [true, false].include?(overlay.fetch("zoom", false))
      return false unless overlay["laser"].nil? || point?(overlay["laser"])

      strokes = overlay["strokes"]
      strokes.is_a?(Array) && strokes.all? { |stroke| stroke.is_a?(Array) && stroke.all? { |point| point?(point) } }
    end

    def point?(point)
      point.is_a?(Array) && point.size == 2 && point.all? { |n| n.is_a?(Numeric) && n.between?(0, 1) }
    end

    def publish(event, ended: false, order: nil)
      @lock.synchronize do
        return if @ended || (order && (@order <=> order) == 1)

        @order = order
        @revision += 1
        @event, @ended = event, ended
        @changed.broadcast
      end
    end

    def stream(writer)
      previous = -1
      loop do
        revision, event, ended = @lock.synchronize do
          @changed.wait(@lock, 5) if @revision == previous && !@ended
          [@revision, @event, @ended] #: [Integer, String, bool]
        end
        writer.write(revision == previous ? ": heartbeat\n\n" : "id: #{revision}\ndata: #{event}\n\n")
        break if ended || @http.status == :Shutdown

        previous = revision
      end
    rescue IOError, SystemCallError
      # EventSource reconnects and receives the latest snapshot.
    end
  end
end
