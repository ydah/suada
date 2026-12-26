# frozen_string_literal: true

require "fileutils"
require "tempfile"
require "tmpdir"
require "uri"
require_relative "browser_output"
require_relative "video_tracks"

module Suada
  module VideoExport
    Visit = Data.define(:index, :step, :frames, :direction, :blackout)

    def self.visits(deck, id, fps)
      raise UsageError, "invalid run ID" unless /\A[0-9a-f]{32}\z/.match?(id)
      parent = File.join(File.dirname(deck.path), ".suada")
      root = File.join(parent, "runs")
      dir = File.join(root, id)
      meta = File.join(dir, "meta.json")
      log = File.join(dir, "events.jsonl")
      invalid_run("unsafe run path") if [parent, root, dir, meta, log].any? { |p| File.symlink?(p) }
      data = JSON.parse(File.read(meta))
      events = File.readlines(log).map { |line| JSON.parse(line) }
      unless data.is_a?(Hash) && data["version"] == "suada.run/1" && data["sessionId"] == id && data["ended"] &&
             data["steps"].is_a?(Hash) && events.all? { |e| e.is_a?(Hash) } && events.first&.fetch("kind", nil) == "start" &&
             events.last&.fetch("kind", nil) == "stop" && events.first["atMs"] == 0
        invalid_run("incomplete recording")
      end
      invalid_run("recording uses different rendering settings") unless data["renderingDigest"] == deck.rendering_digest
      previous_ms = 0
      positions = deck.slides.to_h { |s| [s.key, s] }
      timeline = events.map.with_index do |event, i|
        key, number, ms = event.values_at("key", "step", "atMs")
        slide = positions[key]
        unless event["seq"] == i + 1 && ms.is_a?(Integer) && ms >= previous_ms && [true, false].include?(event["blackout"]) &&
               slide && number.is_a?(Integer) && number.between?(1, slide.steps.size) && data["steps"][key].is_a?(Array) &&
               data["steps"][key][number - 1] == Digest::SHA256.hexdigest(slide.steps.fetch(number - 1).html)
          invalid_run("unavailable or changed visit #{key}/#{number} at #{ms} ms")
        end
        previous_ms = ms
        [slide.index, number, ((ms * fps) + 500) / 1000, event["blackout"]] #: [Integer, Integer, Integer, bool]
      end
      prior = nil #: Visit?
      timeline.each_cons(2).map do |pair|
        index, step, start, blackout = pair.fetch(0)
        frames = pair.fetch(1).fetch(2) - start
        invalid_run("non-monotonic visit time") if frames.negative?
        direction = 0
        if prior && !prior.blackout && !blackout
          if index == prior.index && (step - prior.step).abs == 1
            direction = step - prior.step
          elsif index == prior.index + 1 && prior.step == deck.slides.fetch(prior.index).steps.size && step == 1
            direction = 1
          elsif index == prior.index - 1 && step == deck.slides.fetch(index).steps.size && prior.step == 1
            direction = -1
          end
        end
        prior = Visit.new(index, step, frames, direction, blackout)
      end
    rescue SystemCallError, JSON::ParserError => e
      invalid_run(e.message)
    end

    def self.invalid_run(message)
      raise BuildError.new(kind: :asset, code: "SU0904", message:, help: "record a completed run with matching slides in the selected edition")
    end

    # Players guess the color conversion of an untagged video, and Safari cannot play VP9 in RGB.
    COLORS = "pad=ceil(iw/2)*2:ceil(ih/2)*2,scale=out_color_matrix=bt709:out_range=tv,format=yuv420p," \
             "setparams=range=tv:colorspace=bt709:color_primaries=bt709:color_trc=iec61966-2-1"
    CODECS = {
      ".mp4" => ["-c:v", "libx264", "-crf", "18", "-vf", COLORS, "-movflags", "+faststart"],
      ".webm" => ["-c:v", "libvpx-vp9", "-b:v", "0", "-crf", "23", "-vf", COLORS],
      ".gif" => %w[-c:v qtrle -pix_fmt rgb24]
    }.freeze

    def self.write(deck, path, out, fps:, hold:, run: nil, audio: nil, captions: nil, chapters: false, scale: 1)
      BrowserOutput.check_scale(deck, scale)
      extension = File.extname(out).downcase
      codec = CODECS.fetch(extension) { raise UsageError, "video output must end in .mp4, .webm, or .gif" }
      raise UsageError, "video fps and hold must be positive" unless fps.positive? && hold.finite? && hold.positive?

      raise UsageError, "GIF cannot include audio" if extension == ".gif" && audio
      raise UsageError, "audio and timed text require --run" if !run && (audio || captions || chapters)
      sides = {} #: Hash[String, String]
      if run
        recorded = visits(deck, run, fps)
        tracks = VideoTracks.new(deck, recorded, fps, audio:, captions:)
        stem = out.delete_suffix(File.extname(out))
        sides["#{stem}.vtt"] = tracks.captions.to_s if captions
        sides["#{stem}.chapters.vtt"] = tracks.chapters if chapters
        sides.each_key do |file|
          raise UsageError, "choose a new filename for timed text: #{file}" if File.exist?(file) || File.symlink?(file)
        end
        if [audio, captions].compact.any? { |file| File.identical?(file, out) }
          raise UsageError, "video output would overwrite its source"
        end
      end
      target = File.expand_path(out)
      FileUtils.mkdir_p(File.dirname(target))
      Tempfile.create([".suada-video-", extension], File.dirname(target)) do |stage|
        stage_path = stage.path
        stage.close
        Dir.mktmpdir("suada-video") do |dir|
          log = File.join(dir, "ffmpeg.log")
          video = extension == ".gif" ? File.join(dir, "frames.mov") : stage_path
          encode(codec, video, log, fps, audio) do |writer|
            capture(deck, path, fps, hold, recorded, scale:) { |frame| writer.write(frame) }
          end
          write_gif(video, stage_path, log) if extension == ".gif"
        end
        sides.each { |file, content| BrowserOutput.save_file(file) { |tmp| File.write(tmp, content) } }
        File.chmod(0o666 & ~File.umask, stage_path)
        File.rename(stage_path, target)
      end
    end

    # Waits for fonts and images, then tells whether later frames of the step would look the same.
    # ponytail: misses an animated image in a CSS background, which would stay on its first frame
    STILL = <<~JS
      (async () => {
        const root = document.querySelector("#stage .suada-host").shadowRoot;
        const images = [...root.querySelectorAll("img")];
        await document.fonts.ready;
        await Promise.all(images.map(image => image.decode().catch(() => {})));
        const running = [...document.getAnimations(), ...root.getAnimations()].some(animation => animation.playState === "running");
        return !running && !root.querySelector("video, animate, animateTransform, animateMotion, set") &&
          !images.some(image => /\\.(gif|webp|svg)$/i.test(image.src));
      })()
    JS

    def self.capture(deck, path, fps, hold, recorded, scale: 1)
      BrowserOutput.with_page(deck, path, "last") do |page, width, height|
        page.command("Emulation.setDeviceMetricsOverride", width:, height:, deviceScaleFactor: scale, mobile: false)
        page.go_to(URI.join(page.evaluate("location.href").to_s, "index.html").to_s)
        page.evaluate(<<~JS)
          (async () => {
            const deadline = performance.now() + 8000;
            while (!window.suadaTimeline) {
              if (performance.now() > deadline) throw new Error("Suada timeline did not start");
              await new Promise(requestAnimationFrame);
            }
            document.querySelector("nav")?.remove();
            return true;
          })()
        JS
        period = 1000.0 / fps
        if recorded
          recorded.each do |visit|
            next if visit.frames.zero?
            page.evaluate("document.getElementById('stage').hidden = #{visit.blackout}; document.body.style.background = 'black'")
            duration = page.evaluate("window.suadaTimeline.show(#{visit.index}, #{visit.step}, #{visit.direction})").to_f
            still = nil #: String?
            visit.frames.times do |frame|
              time = [frame * period, duration].min
              time = duration if frame == visit.frames - 1
              unless still
                page.evaluate("window.suadaTimeline.seek(#{time})")
                image = frame_png(page)
                still = image if visit.blackout || time == duration
              end
              yield(still || image || raise)
            end
          end
          next
        end
        deck.slides.each_with_index do |slide, index|
          slide.steps.each do |step|
            direction = index.zero? && step.number == 1 ? 0 : 1
            duration = page.evaluate("window.suadaTimeline.show(#{index}, #{step.number}, #{direction})").to_f
            delay = slide.steps[step.number]&.auto
            length = delay ? [delay, duration].max : duration + (hold * 1000)
            image = nil #: String?
            still = false
            (length / period).ceil.times do |frame|
              unless still
                time = [frame * period, duration].min
                page.evaluate("window.suadaTimeline.seek(#{time})")
                still = time == duration && page.evaluate(STILL) == true
                image = frame_png(page)
              end
              yield(image || raise)
            end
          end
        end
      end
    end

    # FFmpeg decodes the frame at once, so a quick compression costs nothing.
    def self.frame_png(page)
      page.command("Page.captureScreenshot", format: "png", optimizeForSpeed: true).fetch("data").unpack1("m0") || raise("empty screenshot")
    end

    # One pass would hold every frame in memory until the palette is ready.
    def self.write_gif(video, target, log)
      palette = "#{video}.png"
      [["-vf", "palettegen", "-update", "1", palette],
       ["-i", palette, "-lavfi", "paletteuse=diff_mode=rectangle", "-loop", "0", target]].each do |args|
        next if system("ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error", "-i", video, *args, "-y", out: File::NULL, err: log)

        raise UsageError, "ffmpeg could not encode the video: #{File.read(log).strip}"
      end
    end

    def self.encode(codec, target, log, fps, audio)
      input, writer = IO.pipe
      writer.binmode
      sound = if audio
                ["-i", File.expand_path(audio), "-map", "0:v", "-map", "1:a:0", "-c:a", target.end_with?(".webm") ? "libopus" : "aac"]
              else
                ["-an"]
              end
      pid = Process.spawn("ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error",
                          "-f", "image2pipe", "-framerate", fps.to_s, "-vcodec", "png", "-i", "pipe:0",
                          *sound, "-map_metadata", "-1", "-fflags", "+bitexact", "-flags:v", "+bitexact",
                          *codec, "-threads", "1", "-y", target, in: input, out: File::NULL, err: log)
      input.close
      begin
        yield writer
      rescue Errno::EPIPE
        # The encoder report below carries the cause.
      ensure
        writer.close
        status = Process.wait2(pid).last
      end
      return if status.success?

      raise UsageError, "ffmpeg could not encode the video: #{File.read(log).strip}"
    rescue Errno::ENOENT => e
      raise unless e.message.include?("ffmpeg")

      raise ToolError, "video export needs ffmpeg\ninstall it from https://ffmpeg.org or with your package manager"
    ensure
      input&.close unless input&.closed?
      writer&.close unless writer&.closed?
    end
    private_class_method :capture, :frame_png, :encode, :write_gif
  end
end
