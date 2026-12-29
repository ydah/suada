# frozen_string_literal: true

require_relative "errors"

module Suada
  Source = Data.define(:path, :dir, :text, :lines) do
    def self.read(path)
      from_text(path, File.binread(path).force_encoding(Encoding::UTF_8))
    rescue SystemCallError => e
      raise BuildError.new(kind: :source, message: Hint.system(e), help: "check the deck path and read access", file: File.expand_path(path))
    end

    def self.from_text(path, text)
      file = File.expand_path(path)
      unless text.valid_encoding?
        line = (text.lines.index { |item| !item.valid_encoding? } || raise) + 1
        raise BuildError.new(kind: :source, message: "invalid UTF-8", help: "save the deck as UTF-8", file:, line:)
      end

      # Markdown shows a NUL character as U+FFFD, and Ruby refuses it in a path.
      text = text.delete_prefix("\uFEFF").gsub(/\r\n?/, "\n").tr("\0", "\uFFFD")
      new(file, File.dirname(file), text, text.lines)
    end
  end
end
