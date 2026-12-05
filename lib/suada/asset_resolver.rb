# frozen_string_literal: true

module Suada
  class AssetResolver
    DEFAULTS = File.expand_path("defaults", __dir__ || raise)
    TYPES = { layouts: "html", css: "css" }.freeze

    attr_reader :inputs

    def initialize(deck)
      @deck = deck
      @dir = File.dirname(deck.path)
      @inputs = [deck.path]
    end

    def files(type)
      requested = @deck.settings[type]
      path = File.expand_path(requested || type.to_s, @dir)
      @inputs << path
      path = File.join(DEFAULTS, type.to_s) unless requested || File.exist?(path)
      extension = ".#{TYPES.fetch(type)}"
      entries = File.directory?(path) ? Dir.glob("*#{extension}", base: path).sort.map { |f| File.join(path, f) } : [path]
      unless entries.any? && entries.all? { |entry| File.file?(entry) }
        raise BuildError.new(kind: :asset, file: @deck.path, line: @deck.settings[:lines]&.[](type),
                             message: "no #{type} files found at '#{requested || path}'",
                             help: "specify an existing #{TYPES.fetch(type)} file or a directory containing one")
      end
      entries.each do |entry|
        next if File.extname(entry).downcase == extension && File.extname(File.realpath(entry)).downcase == extension &&
                !File.identical?(entry, @deck.path)

        raise BuildError.new(kind: :asset, file: @deck.path, line: @deck.settings[:lines]&.[](type),
                             message: "invalid #{type} file '#{entry}'", help: "choose a separate #{extension} file")
      end
      @inputs.concat(entries)
      entries
    end

    def self.read(path)
      text = File.read(path, encoding: "bom|utf-8")
      return text if text.valid_encoding?

      raise BuildError.new(kind: :asset, file: path, message: "invalid UTF-8 in asset", help: "save the file as UTF-8")
    rescue SystemCallError => e
      raise BuildError.new(kind: :asset, file: path, message: e.message, help: "make sure the file can be read")
    end
  end
end
