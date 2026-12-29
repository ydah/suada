# frozen_string_literal: true

require_relative "parser"
require_relative "compilation_context"
require_relative "layout_parser"
require_relative "asset_resolver"
require_relative "mapper"
require_relative "renderer"
require_relative "theme"
require_relative "motion/keyer"

module Suada
  module Deck
    # moved holds the cached slides that were reused at another position, by their new slide number.
    class Parsed < Data.define(:path, :settings, :slides, :plugins, :moved, :files)
      private_class_method :new, :[]

      def self.parse(source, settings = Frontmatter.parse(source), cache: nil, errors: Diagnostics::FailFast, context: nil)
        parser = Parser.new(source, settings)
        return new(source.path, settings, parser.slides(cache:, errors:), parser.plugins, parser.moved.freeze, {}) unless context

        project = context.edition
        slides = parser.slides(cache:, errors:, chapters: project.chapters, files: project.files)
        parsed = new(source.path, settings, slides, parser.plugins, parser.moved.freeze, project.files)
        context.resolver.resolve(project.select(parsed, parser), errors:)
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
          frame, trace = Mapper.select(source, step, layouts, parsed.files.fetch(source.key, parsed.path), previous, dispatch: settings.fetch(:dispatch, "strict"))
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
            # A slide that only moved has the content that passed before.
            passed = cache&.key?(mapped.parsed.moved[source.number])
            mapped.each_step(source) do |frame, trace|
              Checker.check_slide!(frame, mapped.parsed.files.fetch(source.key, mapped.parsed.path)) unless passed
              rows << [frame, trace]
            end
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

    class Rendered < Data.define(:path, :settings, :slides, :css, :assets, :inputs, :layouts, :traces, :keys, :plugins,
                                 :project, :origins, :step_names, :input_digest)
      # An opening picture may have no heading, so take the first heading in the deck.
      def title = settings[:title] || slides.map(&:title).find { |title| !title.empty? }.to_s

      def edition = project.name
      def purpose = project.purpose
      def routes = project.routes
      def keyframes = project.keyframes
      def files = project.files

      # A key can look like a number or a range, so an exact key wins.
      def pick(selection)
        picked = selection.flat_map do |item|
          matches = slides.select { |slide| slide.key == item }
          if matches.empty? && (match = /\A(\d+)(?:-(\d+))?\z/.match(item))
            range = match[1].to_i..(match[2] || match[1]).to_i
            matches = slides.select { |slide| range.cover?(slide.number) }
          end
          raise UsageError, "no slide matches '#{item}'\n#{Hint.near(item, slides.map(&:key), "")}".strip if matches.empty?
          matches
        end
        with(slides: slides & picked)
      end

      def rendering_digest
        runtime = %w[viewer.js motion.js].map { |file| Digest::SHA256.file(File.join(__dir__ || raise, "assets", file)).hexdigest }
        dimensions = settings.fetch(:canvas) { Frontmatter::CANVASES.fetch(settings.fetch(:aspect_ratio)) }
        Digest::SHA256.hexdigest(JSON.generate(["suada.rendering/1", dimensions, settings[:lang], css, plugins.runtime_entries, runtime]))
      end

      def display_digest
        content = slides.map { |s| [s.key, s.html.gsub(/ data-suada-line="\d+"/, "")] }
        Digest::SHA256.hexdigest(JSON.generate(["suada.display/1", rendering_digest, content, assets.keys.sort]))
      end

      def plan_digest
        plan = routes.sort.map { |name, route| [name, route["slides"], route.fetch("budget", Edition::EMPTY).sort] }
        Digest::SHA256.hexdigest(JSON.generate(["suada.plan/1", edition, display_digest, plan, settings[:sections],
                                                settings[:time], slides.map { |s| s.settings[:skip] }, step_names]))
      end

      private_class_method :new, :[]
      private :with

      def self.render(checked, cache: nil, preview: false, errors: Diagnostics::FailFast, stylesheets: {}, context: nil)
        checked => Checked
        path = checked.parsed.path
        context ||= CompilationContext.new(Source.from_text(path, ""), nil, {}, {})
        frames = {} #: Hash[Parser::Slide, Array[Mapper::Frame]]
        frames.compare_by_identity
        digests = {} #: ImageResolver::digests
        # Report a wrong path once and not for each slide.
        ImageResolver.new(path, digests:).resolve(checked.settings[:logo], checked.settings.dig(:lines, :logo), checked.slides.fetch(0)) if checked.settings[:logo] && checked.slides.any?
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
          prior = morph && !missing ? previous : nil
          incoming = prior&.continuity if cache
          slide_bindings = bindings if bindings && (checked.settings[:page_numbers] == "total" || checked.settings[:progress] || group.any?(&:binds_values?))
          entry = nil
          if cache && !incomplete
            entry = cache[source.number]&.reuse(source, index, incoming, moved[source.number], preview, slide_bindings)
          end
          unless entry
            file = checked.parsed.files.fetch(source.key, path)
            keyer = Motion::Keyer.new(file, previous: prior, preview:, missing_previous: incomplete)
            images = ImageResolver.new(path, track: !cache.nil?, chapter: file, digests:)
            slide = Renderer.render_slide(source, group, index, file, images, checked.settings, keyer, preview:, bindings: slide_bindings)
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
        css += "\n#{CodeComparison::STYLE}" if slides.any? { |slide| slide.include?(' data-compare="') }
        css += "\n" + File.read(File.join(__dir__ || raise, "styles", "alerts.css")) if slides.any? { |slide| slide.include?('class="markdown-alert ') }
        css += "\n" + File.read(File.join(__dir__ || raise, "styles", "tasks.css")) if slides.any? { |slide| slide.include?('<input type="checkbox"') }
        css += "\n" + File.read(File.join(__dir__ || raise, "styles", "footer.css")) if slides.any? { |slide| slide.include?('class="suada-footer"') || slide.include?('class="suada-progress"') }
        css += "\n" + File.read(File.join(__dir__ || raise, "styles", "dim.css")) if slides.any? { |slide| slide.include?(" data-dim-background") || slide.include?(' data-backdrop="dark"') }
        css += "\n" + File.read(File.join(__dir__ || raise, "styles", "light.css")) if slides.any? { |slide| slide.include?(' data-backdrop="light"') }
        %w[columns center stack].each do |name|
          css += "\n" + File.read(File.join(__dir__ || raise, "styles", "#{name}.css")) if checked.slides.any? { |frame| frame.layout.file == AssetResolver::NAMED[name] }
        end
        components = checked.slides.flat_map(&:component_layouts).map(&:file)
        styled = slides.any? { |slide| slide.include?(' data-suada-style="') }
        Components::STYLES.each_key do |name|
          next unless styled && slides.any? { |slide| slide.include?(%( data-suada-style="#{name}")) }

          components << File.join(File.dirname(path), "components")
          css += "\n" + File.read(File.join(__dir__ || raise, "styles", "#{name}.css"))
        end
        fonts = checked.resolver.font_assets
        if context.edition.purpose == "public"
          fonts = fonts.select { |name, _| css.include?(URI.encode_uri_component(File.basename(name))) }
        end
        assets.merge!(fonts)
        plugins = checked.parsed.plugins
        if context.edition.purpose == "public"
          plugins.ensure_support!("public")
          assets.merge!(plugins.public_assets)
        else
          assets.merge!(plugins.assets)
        end
        layout_partials = checked.layouts.flat_map { |layout| layout.partials.keys }
        context.digests.merge!(digests)
        inputs = (checked.resolver.inputs + layout_partials + components + assets.values + context.inputs).uniq
        deck = new(path, checked.settings, slides.freeze, css.freeze, assets.freeze, inputs.freeze, checked.layouts, checked.traces,
                   keys.freeze, checked.parsed.plugins, context.edition.selection, context.resolver.origins(checked.slides, path),
                   context.step_names(checked.parsed.slides), context.input_digest(inputs, stylesheets, plugins.versions))
        context.validate_links(deck)
        deck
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
        if preview
          delta = current.line - source.line
          steps = steps.map { |step| step.with(html: Parser::SourceLines.html(step.html, delta)) }.freeze
        end
        with(source: current, slide: slide.with(steps:, settings: current.settings, speaker_notes: current.speaker_notes))
      end
    end

    class Session
      attr_reader :parsed_deck, :layouts

      def initialize(path, preview: false, edition: nil)
        @edition = edition
        @source_cache = {}
        @digests = {}
        @path = File.expand_path(path)
        @preview = preview
        @parsed = {}
        @mappings = {}
        @mappings.compare_by_identity
        @renders = {}
        @layouts = []
        @components = nil
      end

      def compile(text: nil, stylesheets: {}, unsaved: {})
        @parsed_deck = nil
        errors = Diagnostics::Collection.new(@path)
        text ||= unsaved[@path]
        source = text ? Source.from_text(@path, text) : Source.read(@path)
        settings = Frontmatter.parse(source)
        context = CompilationContext.new(source, @edition, unsaved, @source_cache, @digests)
        chapters = context.edition.chapters
        settings[:lang] = Frontmatter.language([source, *chapters].flat_map(&:lines).join) unless chapters.empty? || settings.fetch(:lines).key?(:lang)
        if settings != @settings || !settings.fetch(:plugins, []).empty?
          @parsed.clear
          @layouts = []
          @components = nil
        end
        @settings = settings.dup
        parsed = Deck::Parsed.parse(source, settings, cache: @parsed, errors:, context:)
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
        Deck::Rendered.render(checked, cache: @renders, preview: @preview, errors:, stylesheets:, context:)
      rescue BuildErrors => failure
        failure.errors.each do |error|
          next unless source && error.is_a?(UnknownLayout)
          file = error.file || @path
          lines = file == @path ? source.lines : unsaved.fetch(file) { AssetResolver.read(file) }.lines
          error.locate(lines)
        end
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

    def self.compile(path, edition: nil)
      source = Source.read(path)
      context = CompilationContext.new(source, edition, {}, {})
      parsed = Deck::Parsed.parse(source, context:)
      resolver = AssetResolver.new(parsed)
      layouts = resolver.files(:layouts).map do |file|
        parse_layout(file, AssetResolver.read(file), parsed.plugins.slots)
      end
      mapped = Deck::Mapped.map(parsed, layouts.freeze, resolver)
      Deck::Rendered.render(Deck::Checked.check(mapped), context:)
    end
  end
end
