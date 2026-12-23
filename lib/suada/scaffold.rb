# frozen_string_literal: true

require "fileutils"
require_relative "asset_resolver"

module Suada
  module Scaffold
    DEFAULTS = File.expand_path("defaults", __dir__ || raise)

    def self.create(path, theme:)
      raise UsageError, "theme must be light, dark or talk" unless AssetResolver::OFFICIAL.include?(theme)

      Dir.mkdir(path)
      FileUtils.cp_r(File.join(DEFAULTS, "layouts"), path)
      FileUtils.cp_r(File.join(DEFAULTS, "css"), path)
      FileUtils.cp(File.join(DEFAULTS, "themes", theme, "css", "theme.css"), File.join(path, "css"))
      markdown = File.read(File.join(DEFAULTS, "scaffold/deck.md"))
      File.write(File.join(path, "deck.md"), "---\ntheme: #{theme}\n---\n#{markdown}")
      File.write(File.join(path, ".gitignore"), "dist/\n.suada/\n")
    rescue SystemCallError => e
      raise UsageError, "cannot create #{path}: #{Hint.system(e)}"
    end
  end
end
