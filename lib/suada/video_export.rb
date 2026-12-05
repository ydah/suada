# frozen_string_literal: true

require "fileutils"
require "tempfile"
require "tmpdir"
require "uri"
require_relative "browser_output"

module Suada
  module VideoExport
    CODECS = {
      ".mp4" => %w[-c:v libx264 -crf 18 -pix_fmt yuv420p -vf pad=ceil(iw/2)*2:ceil(ih/2)*2 -movflags +faststart],
      ".webm" => %w[-c:v libvpx-vp9 -b:v 0 -crf 23],
      ".gif" => %w[-c:v gif -loop 0]
    }.freeze

    def self.write(deck, path, out, fps:, hold:)
      extension = File.extname(out).downcase
      codec = CODECS.fetch(extension) { raise UsageError, "video output must end in .mp4, .webm, or .gif" }
      raise UsageError, "video fps and hold must be positive" unless fps.positive? && hold.finite? && hold.positive?

      target = File.expand_path(out)
      FileUtils.mkdir_p(File.dirname(target))
      Tempfile.create([".suada-video-", extension], File.dirname(target)) do |stage|
        stage_path = stage.path
        stage.close
        Dir.mktmpdir("suada-video") do |dir|
          encode(codec, stage_path, File.join(dir, "ffmpeg.log"), fps) do |writer|
            capture(deck, path, fps, hold) { |frame| writer.write(frame) }
          end
        end
        File.rename(stage_path, target)
      end
    end

    def self.capture(deck, path, fps, hold)
      BrowserOutput.with_page(deck, path, "last") do |page, width, height|
        page.command("Emulation.setDeviceMetricsOverride", width:, height:, deviceScaleFactor: 1, mobile: false)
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
        deck.slides.each_with_index do |slide, index|
          slide.steps.each do |step|
            direction = index.zero? && step.number == 1 ? 0 : 1
            duration = page.evaluate("window.suadaTimeline.show(#{index}, #{step.number}, #{direction})").to_f
            delay = slide.steps[step.number]&.auto
            length = delay ? [delay, duration].max : duration + (hold * 1000)
            (length / period).ceil.times do |frame|
              time = [frame * period, duration].min
              page.evaluate("window.suadaTimeline.seek(#{time})")
              yield page.screenshot(format: :png, encoding: :binary)
            end
          end
        end
      end
    end

    def self.encode(codec, target, log, fps)
      input, writer = IO.pipe
      writer.binmode
      pid = Process.spawn("ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error",
                          "-f", "image2pipe", "-framerate", fps.to_s, "-vcodec", "png", "-i", "pipe:0",
                          "-an", "-map_metadata", "-1", "-fflags", "+bitexact", "-flags:v", "+bitexact",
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

      raise UsageError, "install ffmpeg to export video"
    ensure
      input&.close unless input&.closed?
      writer&.close unless writer&.closed?
    end
    private_class_method :capture, :encode
  end
end
