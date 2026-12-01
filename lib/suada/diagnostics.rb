# frozen_string_literal: true

require "pathname"
require_relative "errors"

module Suada
  module Diagnostics
    def self.format(error, color: false, base_dir: Dir.pwd)
      if error.file
        path = Pathname(File.expand_path(error.file, base_dir)).relative_path_from(Pathname(File.expand_path(base_dir)))
        location = [path, error.line].compact.join(":")
      end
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
  end
end
