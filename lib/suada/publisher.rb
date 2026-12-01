# frozen_string_literal: true

require "find"

module Suada
  module Publisher
    PRIVATE_FILES = %w[notes.json present.html presenter.html shell.js presenter.js preview.js].freeze

    def self.run(deck, dir, command)
      raise UsageError, "publish requires -- COMMAND [ARG...]" if command.empty?

      manifest = File.join(dir, "manifest.json")
      reject_file(manifest) unless File.file?(manifest) && !File.symlink?(manifest)
      data = JSON.parse(File.binread(manifest))
      reject_file(manifest) unless data.is_a?(Hash) && data["generator"] == "suada"
      notes = deck.slides.flat_map { |slide| slide.notes.split(/\n\s*\n/) }.reject(&:empty?).uniq.map(&:b)
      Find.find(dir) do |path|
        reject_file(path) if File.symlink?(path) || PRIVATE_FILES.include?(File.basename(path))
        next if File.directory?(path)

        reject_file(path) unless File.file?(path)
        contents = File.binread(path)
        reject_file(path) if notes.any? { |note| contents.include?(note) }
      end
      pid = Process.spawn([command.first, command.first], *command.drop(1))
      status = Process.wait2(pid).last
      status.exitstatus || (128 + status.termsig)
    rescue JSON::ParserError, SystemCallError => e
      raise BuildError.new(kind: :asset, message: e.message, file: dir, help: "check the distribution and deployment command")
    end

    def self.reject_file(path)
      raise BuildError.new(kind: :asset, message: "cannot publish this file", file: path,
                           help: "build a clean Suada distribution before publishing")
    end
    private_class_method :reject_file
  end
end
