# frozen_string_literal: true

require_relative "parser"
require_relative "layout_parser"
require_relative "asset_resolver"
require_relative "mapper"
require_relative "components"
require_relative "renderer"
require_relative "theme"
require_relative "motion/keyer"

module Suada
  module Deck
    # moved holds the cached slides that were reused at another position, by their new slide number.
    class Parsed < Data.define(:path, :settings, :slides, :plugins, :moved)
      private_class_method :new, :[]

      def self.parse(source, settings = Frontmatter.parse(source), cache: nil, errors: Diagnostics::FailFast)
        parser = Parser.new(source, settings)
        slides = parser.slides(cache:, errors:)
        new(source.path, settings, slides, parser.plugins, parser.moved.freeze)
      end
    end

    class Mapped < Data.define(:parsed, :layouts, :resolver, :components)
      private_class_method :new, :[]
      private :with

      def self.map(parsed, layouts, resolver = AssetResolver.new(parsed), components = Components.new(parsed.path, parsed.plugins.slots))
        parsed => Parsed
        new(parsed, layouts, resolver, components)
      end

      def each_mapping
        parsed.slides.each { |source| each_step(source) { |frame, trace| yield frame, trace } }
      end

      def each_step(source)
        previous = nil #: Mapper::Frame?
        source.steps.each do |step|
          frame, trace = Mapper.select(source, step, layouts, parsed.path, previous, dispatch: settings.fetch(:dispatch, "strict"))
          components.assign(frame)
          yield frame, trace
          previous = frame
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

      def self.check(mapped, cache: nil, errors: Diagnostics::FailFast)
        mapped => Mapped
        traces = {} #: Hash[String, String]
        slides = [] #: Array[Mapper::Frame]
        next_cache = {} #: Pipeline::mapping_cache
        next_cache.compare_by_identity

        mapped.parsed.slides.each do |source|
          rows = cache && cache[source]
          unless rows
            rows = [] #: Array[[Mapper::Frame, String]]
            mapped.each_step(source) { |frame, trace| rows << [Checker.check_slide!(frame, mapped.parsed.path), trace] }
          end
          next_cache[source] = rows if cache
          rows.each do |frame, trace|
            traces["#{source.key}/#{frame.step.number}"] = trace
            slides << frame
          end
        rescue BuildError => error
          errors.add(error)
        end
        cache&.replace(next_cache)
        new(mapped.parsed, mapped.layouts, mapped.resolver, slides.freeze, traces.freeze)
      end

      def settings = parsed.settings
    end

    class Rendered < Data.define(:path, :settings, :slides, :css, :assets, :inputs, :layouts, :traces, :keys, :plugins)
      private_class_method :new, :[]
      private :with

      def self.render(checked, cache: nil, preview: false, errors: Diagnostics::FailFast, stylesheets: {})
        checked => Checked
        path = checked.parsed.path
        frames = {} #: Hash[Parser::Slide, Array[Mapper::Frame]]
        frames.compare_by_identity
        checked.slides.each { |frame| (frames[frame.source] ||= []) << frame }
        bindings = Renderer.deck_bindings(checked)
        keys = {} #: Hash[String, Array[String]]
        assets = {} #: Hash[String, String]
        tones = Set.new #: Set[String]
        slides = [] #: Array[Renderer::Slide]
        previous = nil #: Motion::Keyer?
        next_cache = {} #: Pipeline::render_cache
        moved = checked.parsed.moved
        invalid = errors.errors.filter_map(&:slide_number).to_set
        last_number = 0
        missing = false

        checked.parsed.slides.each_with_index do |source, index|
          missing ||= ((last_number + 1)...source.number).any? { |number| invalid.include?(number) }
          last_number = source.number
          group = frames[source]
          unless group
            previous = nil
            missing = true
            next
          end
          morph = source.settings.fetch(:transition, checked.settings.fetch(:transition)) == "morph"
          incomplete = morph && missing
          prior = previous if morph && !missing
          incoming = prior&.continuity if cache
          slide_bindings = bindings if bindings && group.any? { |frame| frame.layout.binds_values? }
          if cache && !incomplete
            entry = cache[source.number]&.reuse(source, index, incoming, moved[source.number], preview, slide_bindings)
          end
          unless entry
            keyer = Motion::Keyer.new(path, previous: prior, preview:, missing_previous: incomplete)
            images = ImageResolver.new(path, track: !cache.nil?)
            slide = Renderer.render_slide(source, group, index, path, images, checked.settings, keyer, preview:, bindings: slide_bindings)
            entry = Pipeline::Entry.new(source, slide, incoming, keyer, images, slide_bindings)
          end
          previous = entry.keyer
          missing = false
          next_cache[source.number] = entry if cache && !incomplete
          slides << entry.slide
          assets.merge!(entry.images.assets)
          keys.merge!(entry.keyer.keys)
          tones.merge(entry.keyer.tones)
        rescue BuildError => error
          errors.add(error)
          previous = nil
          missing = true
        end
        cache&.replace(next_cache)
        raise BuildErrors.new(errors.errors) unless errors.errors.empty?
        css_files = checked.resolver.files(:css)
        css = Theme.build(css_files, checked.slides, checked.layouts, keys, tones.to_a, fonts: checked.resolver.font_urls, stylesheets:)
        assets.merge!(checked.resolver.font_assets)
        assets.merge!(checked.parsed.plugins.assets)
        layout_partials = checked.layouts.flat_map { |layout| layout.partials.keys }
        components = checked.slides.flat_map(&:component_layouts).map(&:file)
        inputs = (checked.resolver.inputs + layout_partials + components + assets.values).uniq
        new(path, checked.settings, slides.freeze, css.freeze, assets.freeze, inputs.freeze, checked.layouts, checked.traces, keys.freeze, checked.parsed.plugins)
      end
    end
  end

  module Pipeline
    class Entry < Data.define(:source, :slide, :incoming, :keyer, :images, :bindings)
      def reuse(current, index, dependency, moved, preview, current_bindings)
        return unless slide.index == index && incoming == dependency && bindings == current_bindings
        return unless source.equal?(current) || source.equal?(moved)
        return unless images.stamps.all? { |file, stamp| stamp && ImageResolver.stamp(file) == stamp }
        return self if source.equal?(current)

        steps = slide.steps
        html = slide.html
        if preview
          delta = current.line - source.line
          steps = steps.map { |step| step.with(html: Parser::SourceLines.html(step.html, delta)) }.freeze
          html = steps.map(&:html).join
        end
        with(source: current, slide: slide.with(steps:, html:, settings: current.settings, speaker_notes: current.speaker_notes))
      end
    end

    class Session
      attr_reader :parsed_deck, :layouts

      def initialize(path, preview: false)
        @path = File.expand_path(path)
        @preview = preview
        @parsed = {}
        @mappings = {}
        @mappings.compare_by_identity
        @renders = {}
        @layouts = []
        @components = nil
      end

      def compile(text: nil, stylesheets: {})
        @parsed_deck = nil
        errors = Diagnostics::Collection.new(@path)
        source = text ? Source.from_text(@path, text) : Source.read(@path)
        settings = Frontmatter.parse(source)
        if settings != @settings || !settings.fetch(:plugins, []).empty?
          @parsed.clear
          @layouts = []
          @components = nil
        end
        @settings = settings.dup
        parsed = Deck::Parsed.parse(source, settings, cache: @parsed, errors:)
        @parsed_deck = parsed
        components = @components ||= Components.new(@path, parsed.plugins.slots)
        resolver = AssetResolver.new(parsed)
        files = resolver.files(:layouts)
        layouts = files.filter_map do |file|
          errors.recover do
            html = AssetResolver.read(file)
            @layouts.find { |layout| layout.file == file && layout.html == html && Pipeline.current_partials?(layout) } ||
              Pipeline.parse_layout(file, html, parsed.plugins.slots)
          end
        end
        raise BuildErrors.new(errors.errors) if layouts.size != files.size
        if components.invalidate! || layouts.size != @layouts.size || layouts.zip(@layouts).any? { |layout, old| !layout.equal?(old) }
          @mappings.clear
          @renders.clear
        end
        @layouts = layouts.freeze
        mapped = Deck::Mapped.map(parsed, @layouts, resolver, components)
        checked = Deck::Checked.check(mapped, cache: @mappings, errors:)
        Deck::Rendered.render(checked, cache: @renders, preview: @preview, errors:, stylesheets:)
      rescue BuildErrors => failure
        failure.errors.each { |error| error.locate(source.lines) if source && error.is_a?(UnknownLayout) }
        raise
      rescue BuildError => error
        raise unless errors
        errors.add(error)
        raise BuildErrors.new(errors.errors)
      end
    end

    def self.parse_layout(file, html, slots = {})
      LayoutParser.parse(name: File.basename(file, File.extname(file)), html:, file:, aliases: slots)
    end

    def self.current_partials?(layout)
      layout.partials.all? do |requested, (resolved, html)|
        File.realpath(requested) == resolved && AssetResolver.read(resolved) == html
      end
    rescue BuildError, SystemCallError
      false
    end

    def self.compile(path)
      parsed = Deck::Parsed.parse(Source.read(path))
      resolver = AssetResolver.new(parsed)
      layouts = resolver.files(:layouts).map do |file|
        parse_layout(file, AssetResolver.read(file), parsed.plugins.slots)
      end
      mapped = Deck::Mapped.map(parsed, layouts.freeze, resolver)
      Deck::Rendered.render(Deck::Checked.check(mapped))
    end
  end
end
