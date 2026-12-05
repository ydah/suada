# frozen_string_literal: true

require_relative "errors"

module Suada
  Source = Data.define(:path, :dir, :text, :lines) do
    def self.read(path)
      file = File.expand_path(path)
      text = File.binread(file).force_encoding(Encoding::UTF_8)
      unless text.valid_encoding?
        line = (text.lines.index { |item| !item.valid_encoding? } || raise) + 1
        raise BuildError.new(kind: :source, message: "invalid UTF-8", help: "save the deck as UTF-8", file:, line:)
      end

      text = text.delete_prefix("\uFEFF").gsub("\r\n", "\n")
      new(file, File.dirname(file), text, text.lines)
    rescue SystemCallError => e
      raise BuildError.new(kind: :source, message: e.message, help: "check the deck path and read access", file:)
    end
  end
end
