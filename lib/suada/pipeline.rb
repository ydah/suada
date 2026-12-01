# frozen_string_literal: true

require_relative "layout_parser"
require_relative "asset_resolver"
require_relative "mapper"
require_relative "renderer"
require_relative "theme"

module Suada
  module Deck
    class Mapped < Data.define(:parsed, :layouts, :resolver)
      private_class_method :new, :[]
      private :with

      def self.map(parsed, layouts, resolver = AssetResolver.new(parsed))
        parsed => Parsed
        new(parsed, layouts, resolver)
      end

      def each_mapping
        # Checking one slide before selecting the next layout keeps errors in source order.
        parsed.slides.each do |source|
          slide, trace = Mapper.select(source, layouts, parsed.path)
          yield slide, trace
        end
      end

      def slides
        # @type var result: Array[Mapper::Slide]
        result = []
        each_mapping { |slide, _trace| result << slide }
        result
      end

      def settings = parsed.settings
    end

    class Checked < Data.define(:parsed, :layouts, :resolver, :slides, :traces)
      private_class_method :new, :[]
      private :with

      def self.check(mapped)
        mapped => Mapped
        # @type var traces: Hash[String, String]
        traces = {}
        # @type var slides: Array[Mapper::Slide]
        slides = []
        mapped.each_mapping do |slide, trace|
          traces[slide.source.key] = trace
          slides << Checker.check_slide!(slide, mapped.parsed.path)
        end
        new(mapped.parsed, mapped.layouts, mapped.resolver, slides.freeze, traces.freeze)
      end

      def settings = parsed.settings
    end

    class Rendered < Data.define(:path, :settings, :slides, :css, :assets, :inputs, :layouts, :traces)
      private_class_method :new, :[]
      private :with

      def self.render(checked)
        checked => Checked
        path = checked.parsed.path
        images = ImageResolver.new(path)
        slides = checked.slides.map.with_index do |slide, index|
          root = Renderer.slide_html(slide, index, path, images)
          source = slide.source
          Renderer::Slide.new(source.key, source.number, index, root.to_html, source.notes, source.settings,
                              root.at_css(".slot-title")&.text.to_s, slide.layout.name)
        end
        css = Theme.build(checked.resolver.files(:css), checked.slides, checked.layouts)
        inputs = (checked.resolver.inputs + images.assets.values).uniq
        new(path, checked.settings, slides.freeze, css.freeze, images.assets.freeze, inputs.freeze, checked.layouts, checked.traces)
      end
    end
  end

  module Pipeline
    def self.compile(path)
      parsed = Parser.parse(path)
      resolver = AssetResolver.new(parsed)
      layouts = resolver.files(:layouts).map do |file|
        LayoutParser.parse(name: File.basename(file, File.extname(file)), html: AssetResolver.read(file), file:)
      end
      mapped = Deck::Mapped.map(parsed, layouts.freeze, resolver)
      Deck::Rendered.render(Deck::Checked.check(mapped))
    end
  end
end
