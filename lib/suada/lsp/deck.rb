# frozen_string_literal: true

module Suada
  class LSP
    class Deck < Document
      attr_reader :errors

      def initialize(uri, text, version)
        super
        @session = Pipeline::Session.new(path, preview: true)
      end

      def compile(stylesheets = {}, unsaved = {})
        @rendered = nil
        @errors = []
        @edition_files = []
        @edition_error = nil
        config = File.join(File.dirname(path), "suada.yml")
        @config_open = unsaved.key?(config)
        rendered = @session.compile(text:, stylesheets:, unsaved:)
        @rendered = rendered
        @dependencies = rendered.inputs
        CompilationContext.broken_links(rendered) { |error| @errors << error }
        load_edition_files(config, unsaved) if rendered.project.configured && !File.symlink?(config)
      rescue BuildErrors => failure
        @errors = failure.errors
      end

      def depends_on?(file)
        @dependencies.to_a.include?(file) || @edition_files.include?(file) || stylesheets.include?(file)
      end

      def references
        raise ArgumentError, @edition_error if @edition_error
        config = File.join(File.dirname(path), "suada.yml")
        paths = stylesheets + @rendered&.files&.values.to_a + @edition_files
        paths << config if (@config_open || File.file?(config)) && !File.symlink?(config)
        paths.uniq
      end

      # A rename must also update files outside the edition used for preview.
      def load_edition_files(config, unsaved)
        parsed = @session.parsed_deck || return
        root = File.dirname(path)
        boundary = File.join(File.realpath(root), "")
        text = unsaved.fetch(config) { AssetResolver.read(config) }
        settings = Psych.safe_load(text)
        raise ArgumentError, "invalid editions" unless settings.is_a?(Hash) && settings["editions"].is_a?(Hash)
        settings.fetch("editions").each_value do |options|
          raise ArgumentError, "invalid edition settings" unless options.is_a?(Hash)
          replacements = options.fetch("replace", Edition::EMPTY)
          raise ArgumentError, "invalid edition replacements" unless replacements.is_a?(Hash)
          replacements.each_value do |name|
            raise ArgumentError, "invalid replacement path" unless name.is_a?(String) && !name.start_with?("/")
            file = File.expand_path(name, root)
            real = File.exist?(file) || File.symlink?(file) ? File.realpath(file) : File.join(File.realpath(File.dirname(file)), File.basename(file))
            unless real.start_with?(boundary) && (!File.exist?(file) || File.file?(file))
              raise ArgumentError, "replacement must be a file inside the deck"
            end
            @edition_files << file
          end
          next unless options.key?("css")
          css = options.fetch("css")
          raise ArgumentError, "invalid edition stylesheet" unless css.is_a?(String) && !css.empty?
          alternate = parsed.with(settings: parsed.settings.merge(css:))
          @edition_files.concat(AssetResolver.new(alternate).files(:css).select { |file| File.realpath(file).start_with?(boundary) })
        end
      rescue ArgumentError, BuildError, SystemCallError, Psych::Exception => error
        @edition_error = error.message
      end
      private :load_edition_files

      def uses_slide_key?(name)
        @session.parsed_deck&.slides.to_a.any? { |slide| slide.key == name }
      end

      def source_locations(doc, point, reverse)
        root = File.dirname(path)
        line = point.fetch("line") + 1
        @rendered&.origins.to_a.filter_map do |origin|
          source = origin["source"]
          next unless source
          file = File.expand_path(source.fetch("file"), root)
          declaration = origin.fetch("declaredAt")
          markdown = File.expand_path(declaration.fetch("file"), root)
          if reverse
            next unless doc.path == file && source.fetch("lines").include?(line)
            row = declaration.fetch("line") - 1
            at = { line: row, character: 0 }
            { uri: LSP.uri(markdown), range: { start: at, end: at } }
          else
            next unless doc.path == markdown && declaration.fetch("line") == line
            next if doc.token_at(point)
            number = source.fetch("lines").first
            next unless number
            at = { line: number - 1, character: origin.fetch("removedPrefixes").first.length }
            { uri: LSP.uri(file), range: { start: at, end: at } }
          end
        end
      end

      def stylesheets
        parsed = @session.parsed_deck
        return [] unless parsed
        root = File.realpath(File.dirname(path)) + File::SEPARATOR
        AssetResolver.new(parsed).files(:css).select { |file| File.realpath(file).start_with?(root) }
      rescue BuildError, SystemCallError
        []
      end

      def local_slides
        (@session.parsed_deck&.slides || []).reject { |slide| @rendered&.files&.key?(slide.key) }
      end

      def slide_step(point)
        line = point.fetch("line") + 1
        slides = local_slides
        slide = slides.reverse_each.find { |s| s.line <= line } || slides.first
        return unless slide
        step = slide.steps.select { |s| s.line <= line }.max_by(&:line) || slide.steps.fetch(0)
        [slide, step]
      end

      def hover(point)
        slide, step = slide_step(point)
        trace = @rendered&.traces&.[]("#{slide.key}/#{step.number}") if slide && step
        { contents: { kind: "plaintext", value: trace } } if trace
      end

      def preview(point)
        slide, step = slide_step(point)
        rendered = @rendered
        return unless rendered && slide && step
        page = rendered.slides.find { |item| item.key == slide.key } || raise
        width, height = rendered.settings.fetch(:canvas) { Frontmatter::CANVASES.fetch(rendered.settings.fetch(:aspect_ratio, "16:9")) }
        previous = page.steps.fetch(step.number - 2).html if step.number > 1
        { width:, height:, previous:, html: page.steps.fetch(step.number - 1).html, css: rendered.css, line: step.line - 1,
          assets: rendered.assets.to_h { |name, file| [name.split("/").map { |part| URI.encode_uri_component(part) }.join("/"), LSP.uri(file)] } }
      end

      def symbols
        slides = local_slides
        result = [] #: Array[LSP::object]
        section = nil #: LSP::object?
        slides.each_with_index do |slide, i|
          first = slide.line - 1
          last = slides[i + 1]&.line || (lines.size + 2)
          selection = line_range(first)
          full = line_range(first, last - 2)
          if (name = slide.settings[:section])
            children = [] #: Array[LSP::object]
            section = { name:, kind: 3, selectionRange: selection, range: full.dup, children: }
            result << (section || raise)
          end
          item = { name: slide.key, kind: 5, range: full, selectionRange: selection }
          if section
            section[:children] << item
            section[:range][:end] = full[:end]
          else
            result << item
          end
        end
        result
      end

      def motion_candidates(slide, step, from)
        return [] unless slide && step

        deck = @rendered
        if deck
          page = deck.slides.find { |item| item.key == slide.key }
          return [] unless page
          frames = from ? page.steps.take(step.number - 1) : [page.steps.fetch(step.number - 1)]
          if from && step.number == 1 && page.index.positive? && page.steps.first.transition == "morph"
            frames = [deck.slides.fetch(page.index - 1).steps.fetch(-1)]
          end
          return frames.flat_map do |frame|
            Nokogiri::HTML5.fragment(frame.html).css("[data-k]").map { |node| node["data-k"].to_s }
          end.select { |key| Attributes::KEY.match?(key) }
        end
        steps = from ? slide.steps.take(step.number - 1) : [step]
        lines = steps.flat_map { |frame| frame.fragments.map(&:line) }
        tokens.select { |t| t.definition && t.kind == :element && lines.include?(position(t.start).fetch(:line) + 1) }.map(&:name)
      end

      def completion(point)
        index = point.fetch("line")
        prefix = lines.fetch(index)[0, offset(point) - @starts.fetch(index)].to_s
        slide, step = slide_step(point)
        layouts = @session.layouts
        labels = case prefix
                 when /(?:\blayout\s*=\s*["']?|"layout"\s*:\s*")[^"'\s}]*\z/ then layouts.map(&:name)
                 when /\bslot=["']?[\w-]*\z/
                   selected = step&.attrs&.[](:layout) || slide&.settings&.[](:layout)
                   contracts = selected ? layouts.select { |l| l.name == selected } : layouts
                   contracts.flat_map { |l| l.slots.keys }
                 when /\b(from|call)=(?:["'][^"']*|[\w-]*)\z/
                   motion_candidates(slide, step, Regexp.last_match(1) == "from")
                 else
                   case lines.fetch(index)
                   when /\A:::/ then Parser::SlotFence::OPTIONS.keys
                   when /\A\+\+\+/ then Parser::StepSplitter::OPTIONS.keys
                   when /\A {0,3}(?:`{3,}|~{3,})/ then Parser::CodeAttributes::OPTIONS.keys
                   when /\A\s*<!--/ then Parser::PageSettings::KEYS
                   else Parser::InlineSpans::OPTIONS.keys
                   end
                 end
        labels.map(&:to_s).uniq.sort.map { |label| { label: } }
      end
    end
  end
end
