# frozen_string_literal: true

require "open3"

module Suada
  class VideoTracks
    attr_reader :captions, :chapters

    def initialize(deck, visits, fps, captions: nil, audio: nil)
      frames = 0
      groups = visits.chunk(&:index).map do |index, group|
        start = (frames * 1000.0 / fps).round
        frames += group.sum(&:frames)
        finish = (frames * 1000.0 / fps).round
        title = deck.slides.fetch(index).title
        cue(start, finish, title) if finish > start
      end
      @duration = (frames * 1000.0 / fps).round
      raise UsageError, "recording contains no video frames" if @duration.zero?
      @chapters = "WEBVTT\n\n" + groups.compact.join
      @captions = read_captions(captions) if captions
      check_audio(audio, fps) if audio
    end

    private

    def check_audio(path, fps)
      raise UsageError, "choose a local audio file" unless File.file?(path)
      output, status = Open3.capture2("ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries", "stream=duration",
                                      "-of", "default=nw=1:nk=1", File.expand_path(path))
      duration = Float(output, exception: false)
      unless status.success? && duration && ((duration * 1000) - @duration).abs <= 1000.0 / fps
        raise UsageError, "audio must match the recorded #{@duration} ms within one frame"
      end
    rescue Errno::ENOENT
      raise ToolError, "ffprobe checks the audio duration\ninstall it with ffmpeg from https://ffmpeg.org or with your package manager"
    end

    def read_captions(path)
      entries = JSON.parse(Source.read(path).text)
      raise UsageError, "captions must be a JSON array" unless entries.is_a?(Array)
      previous = 0
      result = +"WEBVTT\n\n"
      entries.each_with_index do |item, index|
        raise UsageError, "expected caption #{index + 1} to be an object" unless item.is_a?(Hash)
        start, finish, text = item.values_at("startMs", "endMs", "text")
        unless start.is_a?(Integer) && finish.is_a?(Integer) && start >= previous && finish.between?(start + 1, @duration) &&
               text.is_a?(String) && !text.strip.empty?
          raise UsageError, "caption #{index + 1} overlaps, lacks text or is outside the recording"
        end
        result << cue(start, finish, text)
        previous = finish
      end
      result
    rescue JSON::ParserError
      raise UsageError, "invalid caption JSON"
    end

    def cue(start, finish, text)
      "#{timestamp(start)} --> #{timestamp(finish)}\n#{CGI.escapeHTML(text.split.join(' '))}\n\n"
    end

    def timestamp(ms)
      format("%02d:%02d:%02d.%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
    end
  end
end
