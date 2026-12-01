# frozen_string_literal: true

require_relative "layout_parser"
require_relative "asset_resolver"
require_relative "mapper"
require_relative "renderer"
require_relative "theme"
require_relative "motion/keyer"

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
          # @type var previous: Mapper::Frame?
          previous = nil
          source.steps.each do |step|
            frame, trace = Mapper.select(source, step, layouts, parsed.path, previous)
            yield frame, trace
            previous = frame
          end
        end
      end

      def slides
        # @type var result: Array[Mapper::Frame]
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
        # @type var slides: Array[Mapper::Frame]
        slides = []
        mapped.each_mapping do |slide, trace|
          traces["#{slide.source.key}/#{slide.step.number}"] = trace
          slides << Checker.check_slide!(slide, mapped.parsed.path)
        end
        new(mapped.parsed, mapped.layouts, mapped.resolver, slides.freeze, traces.freeze)
      end

      def settings = parsed.settings
    end

    class Rendered < Data.define(:path, :settings, :slides, :css, :assets, :inputs, :layouts, :traces, :keys)
      private_class_method :new, :[]
      private :with

      def self.render(checked)
        checked => Checked
        path = checked.parsed.path
        images = ImageResolver.new(path)
        keyer = Motion::Keyer.new(path)
        slides = checked.slides.group_by(&:source).map.with_index do |(source, frames), index|
          Renderer.render_slide(source, frames, index, path, images, checked.settings, keyer)
        end
        css = Theme.build(checked.resolver.files(:css), checked.slides, checked.layouts, keyer.keys, keyer.tones)
        inputs = (checked.resolver.inputs + images.assets.values).uniq
        new(path, checked.settings, slides.freeze, css.freeze, images.assets.freeze, inputs.freeze, checked.layouts, checked.traces, keyer.keys.freeze)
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
