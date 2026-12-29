# frozen_string_literal: true

require "digest"
require "uri"

module Suada
  class AssetResolver
    DEFAULTS = File.expand_path("defaults", __dir__ || raise)
    # Used only by slides that name them, so they never compete with a deck's own layouts.
    NAMED = %w[untitled columns center stack].to_h { |name| [name, File.join(DEFAULTS, "named_layouts", "#{name}.html")] }.freeze
    OFFICIAL = %w[light dark talk].freeze
    TYPES = { layouts: %w[.html], css: %w[.css], fonts: %w[.woff .woff2 .ttf .otf] }.freeze

    attr_reader :inputs

    def initialize(deck)
      @deck = deck
      @dir = File.dirname(deck.path)
      @inputs = [deck.path]
      name = deck.settings[:theme]
      @theme = if OFFICIAL.include?(name)
                 File.join(DEFAULTS, "themes", name)
               elsif name
                 spec = Gem::Specification.stubs_for("suada-theme-#{name}").first
                 fail_asset(:theme, "theme '#{name}' is not installed", Hint.near(name, OFFICIAL, "install suada-theme-#{name} in the active bundle")) unless spec
                 spec.full_gem_path
               end
    end

    def files(type)
      requested = @deck.settings[type]
      theme = @theme
      local_path = File.absolute_path(requested || type.to_s, @dir)
      paths = if requested
                # Explicit absolute paths may also select an asset inside the active theme.
                if theme && local_path.start_with?(File.join(theme, ""))
                  files_at(theme, local_path, type)
                else
                  local = files_at(@dir, requested, type)
                  if local.empty? && theme && !File.exist?(local_path) && !requested.start_with?(File::SEPARATOR)
                    files_at(theme, requested, type)
                  else
                    local
                  end
                end
              elsif theme
                packaged = files_at(theme, type.to_s, type)
                if OFFICIAL.include?(@deck.settings[:theme]) && type != :fonts
                  packaged = files_at(DEFAULTS, type.to_s, type) + packaged
                end
                # A deck can replace a theme asset without changing its name or order.
                (packaged + files_at(@dir, type.to_s, type)).to_h { |f| [File.basename(f), f] }.sort.map(&:last)
              else
                files_at(@dir, type.to_s, type)
              end
      if paths.empty? && !requested && type != :fonts && !File.exist?(File.join(@dir, type.to_s))
        paths = files_at(DEFAULTS, type.to_s, type)
      end
      if paths.empty? && type != :fonts
        fail_asset(type, "no #{type} files found at '#{requested || type}'", "specify a file or directory containing #{TYPES.fetch(type).join(', ')}")
      end
      paths += named_layouts.reject { |named| paths.any? { |path| File.basename(path) == File.basename(named) } } if type == :layouts
      @inputs.concat(paths)
      paths
    end

    def named_layouts
      requested = @deck.slides.flat_map { |slide| [slide.settings[:layout], *slide.steps.map { |step| step.attrs[:layout] }] }
      NAMED.filter_map { |name, file| file if requested.include?(name) }
    end
    private :named_layouts

    def font_assets
      @font_assets ||= files(:fonts).to_h do |file|
        digest = Digest::SHA256.file(file).hexdigest[0, 16]
        ["assets/#{digest}-#{File.basename(file)}", file]
      end
    end

    def font_urls
      font_assets.to_h do |relative, file|
        [File.basename(file), "assets/#{URI.encode_uri_component(File.basename(relative))}"]
      end
    end

    def files_at(root, relative, type)
      path = File.absolute_path(relative, root)
      unless path == root || path.start_with?(File.join(root, ""))
        fail_asset(type, "invalid #{type} path '#{relative}'", "choose a path inside the deck or theme")
      end
      @inputs << path
      return [] unless File.exist?(path) || File.symlink?(path)

      check_location(root, path, type)
      extensions = TYPES.fetch(type)
      entries = if File.directory?(path)
                  Dir.children(path).sort.filter_map { |name| File.join(path, name) if extensions.include?(File.extname(name).downcase) }
                else
                  [path]
                end
      entries.each do |entry|
        real = check_location(root, entry, type)
        unless File.file?(real) && extensions.include?(File.extname(entry).downcase) &&
               extensions.include?(File.extname(real).downcase) && !File.identical?(real, @deck.path)
          fail_asset(type, "invalid #{type} file '#{entry}'", "choose a separate #{extensions.join(', ')} file")
        end
      end
      entries
    rescue SystemCallError => e
      fail_asset(type, e.message, "choose a readable asset inside the deck or theme")
    end
    private :files_at

    def check_location(root, path, type)
      real = File.realpath(path)
      boundary = File.realpath(root)
      return real if real == boundary || real.start_with?(File.join(boundary, ""))

      fail_asset(type, "invalid #{type} path '#{path}'", "choose a path inside the deck or theme")
    end
    private :check_location

    def fail_asset(type, message, help)
      raise BuildError.new(kind: :asset, file: @deck.path, line: @deck.settings[:lines]&.[](type), message:, help:)
    end
    private :fail_asset

    def self.read(path)
      text = File.read(path, encoding: "bom|utf-8")
      return text if text.valid_encoding?

      raise BuildError.new(kind: :asset, file: path, message: "invalid UTF-8 in asset", help: "save the file as UTF-8")
    rescue SystemCallError => e
      raise BuildError.new(kind: :asset, file: path, message: Hint.system(e), help: "make sure the file can be read")
    end
  end
end
