# frozen_string_literal: true

module Suada
  class Trace
    private

    def read_frames
      text = Source.read(@file).text

      data = JSON.parse(text, allow_duplicate_key: false)
      unless data.is_a?(Hash) && %w[suada.trace/1].include?(data["version"])
        fail_at("expected suada.trace/1 or suada.terminal/1")
      end
      @title = literal(data["title"])

      @tokens = labels(data["tokens"])
      data["frames"]
    end
  end
end
