# frozen_string_literal: true

require "fileutils"

module Suada
  module Scaffold
    DEFAULTS = File.expand_path("defaults", __dir__ || raise)

    def self.create(path, theme:)
      raise UsageError, "theme must be light or dark" unless %w[light dark].include?(theme)

      Dir.mkdir(path)
      FileUtils.cp_r(File.join(DEFAULTS, "layouts"), path)
      FileUtils.cp_r(File.join(DEFAULTS, "css"), path)
      if theme == "dark"
        File.write(File.join(path, "css", "dark.css"),
                   ".suada-slide { background: #171a20; color: #f6f5ef; }\n")
      end
      FileUtils.cp(File.join(DEFAULTS, "scaffold/deck.md"), path)
      File.write(File.join(path, ".gitignore"), "dist/\n.suada/\n")
    rescue SystemCallError => e
      raise UsageError, e.message
    end
  end
end
