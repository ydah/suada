# frozen_string_literal: true

require "pathname"
require "json"
require_relative "errors"

module Suada
  module Diagnostics
    VERSION = "suada.diagnostics/1"

    def self.json(errors, base_dir: Dir.pwd)
      diagnostics = errors.map do |error|
        diagnostic = error.diagnostic
        diagnostic.to_h.merge(span: diagnostic.span.to_h.merge(file: relative_file(error, base_dir)&.to_s))
      end
      JSON.generate(version: VERSION, diagnostics:)
    end

    def self.format(error, color: false, base_dir: Dir.pwd)
      path = relative_file(error, base_dir)
      location = [path, error.line].compact.join(":") if path
      if error.slide_number
        slide = "slide #{error.slide_number}"
        slide += " ('#{error.slide_key}')" if error.slide_key
      end
      prefix = [location, slide, ("step #{error.step_number}" if error.step_number)].compact.join(", ")
      message = [prefix, error.message].reject(&:empty?).join(": ")
      label = color ? "\e[31merror:\e[0m" : "error:"
      hint = color ? "\e[36mhelp:\e[0m" : "help:"
      "#{label} #{message}\n #{hint} #{error.help}\n"
    end

    def self.relative_file(error, base_dir)
      return unless error.file

      Pathname(File.expand_path(error.file, base_dir)).relative_path_from(Pathname(File.expand_path(base_dir)))
    end
    private_class_method :relative_file
  end
end
