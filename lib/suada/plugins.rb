# frozen_string_literal: true

require "digest"
require "tempfile"
require_relative "attributes"
require_relative "fragment"

module Suada
  # Gem entry points register a definition. Only a deck's selected definitions receive a registry.
  def self.plugin(name, &definition)
    capture = Thread.current[:suada_plugin_definition]
    raise ArgumentError, "unexpected plugin registration: #{name}" unless capture && capture.first == name && capture.size == 1 && definition

    capture << definition
  end

  class Plugins
    NAME = /\A[a-z][a-z0-9]*(?:-[a-z0-9]+)*\z/
    OFFICIAL = %w[qr mermaid ruby-wasm].freeze
    EXPORTS = %w[pdf png webp pptx handout video].freeze
    STANDARD = %w[public html single-file static reduced pdf png webp pptx handout video].freeze
    DEFINITIONS = {}
    LOCK = Mutex.new
    Input = Data.define(:source, :attrs, :line)
    SlotType = Data.define(:base, :predicate)
    class CachedImage < Fragment::Image
    end

    attr_reader :names, :slots, :assets, :runtime_entries, :hooks, :transitions, :capabilities, :versions, :public_assets

    def self.for(path, settings)
      return EMPTY if settings.fetch(:plugins, []).empty?
      new(path, settings)
    end

    def self.definition(name, root, entry)
      file = File.realpath(File.join(root, entry))
      raise ArgumentError, "entry point escapes its plugin directory" unless file.start_with?(File.realpath(root) + "/") && File.file?(file)
      LOCK.synchronize do
        DEFINITIONS[file] ||= begin
          capture = [name] #: Array[untyped]
          previous = Thread.current[:suada_plugin_definition]
          begin
            Thread.current[:suada_plugin_definition] = capture
            Kernel.load(file, true)
          ensure
            Thread.current[:suada_plugin_definition] = previous
          end
          capture.fetch(1) { raise ArgumentError, "#{entry} must register '#{name}'" }
        end
      end
    end

    def initialize(path, settings)
      @path = path
      @names = settings.fetch(:plugins, []).dup.freeze
      @slots = {}
      @versions = {}
      @capabilities = {}
      @public_assets = {}
      @assets = {}
      @runtime_entries = []
      @transitions = Attributes::TRANSITIONS.dup
      @hooks = { fence: {}, directive: {}, lint: {}, backend: {}, transform: {} }
      line = settings.dig(:lines, :plugins)
      @names.each do |name|
        begin
          if OFFICIAL.include?(name)
            root = File.join(__dir__ || raise, "plugins")
            entry = "#{name}.rb"
            version = VERSION
          else
            unless ENV.fetch("SUADA_TRUSTED_PLUGINS", "").split.include?(name)
              raise BuildError.plugin(path, line, "plugin '#{name}' needs operator permission in SUADA_TRUSTED_PLUGINS")
            end
            spec = Gem::Specification.find_by_name("suada-plugin-#{name}")
            root, entry, version = spec.full_gem_path, "lib/suada-plugin-#{name}.rb", spec.version.to_s
            spec.activate
          end
          @versions[name] = version.freeze
          api = Registration.new(self, name, version, root, path, settings.fetch(:trusted_html, []).include?(name))
          self.class.definition(name, root, entry).call(api)
        rescue LoadError, StandardError => e
          raise BuildError.plugin(path, line, "cannot load plugin '#{name}': #{e.message}")
        end
      end
      hooks.each_value { |group| group.each_value(&:freeze); group.freeze }
      hooks.freeze
      slots.freeze
      assets.freeze
      public_assets.freeze
      versions.freeze
      capabilities.freeze
      transitions.freeze
      runtime_entries.each(&:freeze)
      runtime_entries.freeze
    end

    EMPTY = new("", {})

    def ensure_support!(output)
      names.each do |name|
        supported = capabilities[name]
        next if supported ? supported.include?(output) : output != "public"

        raise BuildError.plugin(@path, nil, "plugin '#{name}' does not declare support for '#{output}'; choose a supported output or disable it")
      end
    end

    def run(kind, name, value, line = nil)
      api, callback = hooks.fetch(kind).fetch(name)
      context = Context.new(api, line || 1)
      result = callback.call(value, context)
      return context.fragment(result) if %i[fence directive].include?(kind)

      result
    rescue BuildError
      raise
    rescue StandardError => e
      raise BuildError.plugin(@path, line, "plugin #{kind} '#{name}': #{e.message}")
    end

    class Registration
      attr_reader :path, :name, :version, :html_allowed

      def initialize(registry, name, version, root, path, permission)
        @registry, @name, @version, @root, @path = registry, name, version, root, path
        @permission = permission
        @html_allowed = false
      end

      def trusted_html = @html_allowed = @permission

      def fence(name, &block) = add(:fence, name, block)
      def directive(name, &block) = add(:directive, name, block, %w[slot call use k tone below])
      def backend(name, &block) = add(:backend, name, block, EXPORTS)
      def lint(name, &block) = add(:lint, name, block, %w[overflow min-font-size contrast missing-alt word-count font-not-loaded unused-layout heavy-motion])
      def transform(&block) = add(:transform, @name, block)

      def slot_type(name, accepts:, &predicate)
        raise ArgumentError, "invalid slot type '#{name}'" unless NAME.match?(name) && !ACCEPTS.key?(name.to_sym) && !@registry.slots.key?(name) && ACCEPTS.key?(accepts)

        @registry.slots[name] = SlotType.new(accepts, predicate)
      end

      def supports(*outputs)
        unless !outputs.empty? && outputs.all? { |item| NAME.match?(item) } && !@registry.capabilities.key?(name)
          raise ArgumentError, "declare supported outputs once, using lowercase names"
        end
        @registry.capabilities[name] = outputs.map(&:freeze).freeze
      end

      def runtime(path, transitions: [])
        transitions.each do |name|
          raise ArgumentError, "invalid or duplicate transition '#{name}'" unless NAME.match?(name) && !@registry.transitions.include?(name)
          @registry.transitions << name
        end

        raise ArgumentError, "runtime must be a relative .js or .mjs path" unless %w[.js .mjs].include?(File.extname(path)) && !path.start_with?("/") && !path.split("/").include?("..")

        file = File.realpath(File.join(@root, path))
        raise ArgumentError, "runtime escapes plugin directory" unless file.start_with?(File.realpath(@root) + "/") && File.file?(file)

        src = asset(file, public: true)
        integrity = "sha256-#{Digest::SHA256.file(file).base64digest}"
        @registry.runtime_entries << { src:, integrity: }
      end

      def asset(file, public: false)
        basename = File.basename(file)
        raise ArgumentError, "unsupported asset filename '#{basename}'" unless /\A[a-zA-Z0-9][\w.-]*\z/.match?(basename) && File.file?(file)
        src = "assets/#{Digest::SHA256.file(file).hexdigest[0, 16]}-#{basename}"
        @registry.assets[src] = file
        @registry.public_assets[src] = file if public
        src
      end

      private

      def add(kind, name, callback, reserved = [])
        table = @registry.hooks.fetch(kind)
        unless NAME.match?(name) && callback && !table.key?(name) && !reserved.include?(name)
          raise ArgumentError, "invalid or duplicate #{kind} '#{name}'"
        end
        table[name] = [self, callback]
      end
    end

    class Context
      SVG_ELEMENTS = %w[svg g defs path rect circle ellipse polygon polyline line text tspan title desc marker clipPath pattern linearGradient radialGradient stop].freeze
      SVG_ATTRS = %w[id viewBox width height x y dx dy x1 x2 y1 y2 cx cy r rx ry d points transform fill stroke stroke-width stroke-dasharray opacity font-family font-size font-weight text-anchor dominant-baseline marker-end marker-start markerUnits markerWidth markerHeight refX refY orient clip-path offset stop-color gradientUnits shape-rendering preserveAspectRatio].freeze
      attr_reader :line, :path

      def initialize(api, line)
        @api = api
        @path, @line = api.path, line
      end

      def paragraph(text) = Fragment::Paragraph.new(line, "<p>#{CGI.escapeHTML(text)}</p>")

      def cache(input)
        key = Digest::SHA256.hexdigest([@api.name, @api.version, input].join("\0"))
        File.binread(store(key) { yield })
      end

      def image(bytes, alt:, extension: "svg")
        raise ArgumentError, "expected svg or png" unless %w[svg png].include?(extension)
        bytes = clean_svg(bytes) if extension == "svg"
        name = "#{Digest::SHA256.hexdigest(bytes)}.#{extension}"
        file = store(name) { bytes }
        raise ArgumentError, "invalid cached image" unless Digest::SHA256.file(file).hexdigest == File.basename(name, ".*")

        CachedImage.new(line, alt, ".suada/cache/#{name}", {})
      end

      def fragment(value)
        case value
        when Fragment::Heading
          raise ArgumentError, "invalid heading level" unless (1..6).cover?(value.level)
          value.with(line:, inline_html: clean(value.inline_html))
        when Fragment::Paragraph, Fragment::List, Fragment::Blockquote, Fragment::Table then value.with(line:, html: clean(value.html))
        when Fragment::Image
          value.with(line:, attrs: {})
        when Fragment::Media
          raise ArgumentError, "invalid media element" unless %w[video audio].include?(value.element)
          value.with(line:)
        when Fragment::Code then value.with(line:)
        when Fragment::Component then value.with(children: value.children.map { |part| fragment(part) })
        when String
          raise ArgumentError, "raw HTML requires trusted_html permission" unless @api.html_allowed
          Fragment::Paragraph.new(line, clean(value))
        else raise ArgumentError, "expected a Suada fragment"
        end
      end

      private

      def clean_svg(bytes)
        doc = Nokogiri::XML(bytes) { |options| options.strict.nonet }
        root = doc.root
        unless !doc.internal_subset && root && root.name == "svg" && root.namespace&.href == "http://www.w3.org/2000/svg"
          raise ArgumentError, "expected an SVG document"
        end
        root.traverse do |node|
          next if node.text?
          unless node.element? && node.namespace&.href == root.namespace&.href && SVG_ELEMENTS.include?(node.name)
            node.remove
            next
          end
          node.attribute_nodes.each do |attr|
            value = attr.value
            unless !attr.namespace && SVG_ATTRS.include?(attr.name) && !value.match?(/[\\\x00-\x1f]/) &&
                   !(value.include?("(") && %w[fill stroke clip-path marker-start marker-end].include?(attr.name) &&
                     !/\A(?:url\(#[\w-]+\)|rgba?\([\d., %]+\))\z/i.match?(value))
              node.remove_attribute(attr.name)
            end
          end
        end
        root.to_xml
      end

      def clean(html)
        doc = Nokogiri::HTML5.fragment(html)
        doc.css("*").each do |node|
          unless Components::ELEMENTS.include?(node.name) && !%w[slot section].include?(node.name)
            node.remove
            next
          end
          node.attribute_nodes.each do |attr|
            node.remove_attribute(attr.name) unless @api.html_allowed && %w[class title lang dir].include?(attr.name)
          end
        end
        doc.to_html
      end

      def store(name)
        dir = File.realpath(File.dirname(path))
        %w[.suada cache].each do |part|
          dir = File.join(dir, part)
          begin
            Dir.mkdir(dir)
          rescue Errno::EEXIST
            raise ArgumentError, "invalid plugin cache directory" unless File.directory?(dir) && !File.symlink?(dir)
          end
        end
        file = File.join(dir, name)
        raise ArgumentError, "invalid plugin cache entry" if File.symlink?(file) || (File.exist?(file) && !File.file?(file))
        return file if File.file?(file)

        Tempfile.create(".suada-", dir) do |temp|
          temp.binmode
          temp.write(yield)
          temp.close
          File.rename(temp.path, file)
        end
        file
      end
    end
  end
end
