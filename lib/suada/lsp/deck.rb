# frozen_string_literal: true

module Suada
  class LSP
    class Deck < Document
      attr_reader :errors

      def initialize(uri, text, version)
        super
        @session = Pipeline::Session.new(path, preview: true)
      end

      def compile(stylesheets = {})
        @rendered = nil
        @errors = []
        @rendered = @session.compile(text:, stylesheets:)
      rescue BuildErrors => failure
        @errors = failure.errors
      end

      def stylesheets
        parsed = @session.parsed_deck
        return [] unless parsed
        root = File.realpath(File.dirname(path)) + File::SEPARATOR
        AssetResolver.new(parsed).files(:css).select { |file| File.realpath(file).start_with?(root) }
      rescue BuildError, SystemCallError
        []
      end

      def slide_step(point)
        line = point.fetch("line") + 1
        slides = @session.parsed_deck&.slides || []
        slide = slides.reverse_each.find { |s| s.line <= line } || slides.first
        return unless slide
        step = slide.steps.reverse_each.find { |s| s.line <= line } || slide.steps.fetch(0)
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
        { width:, height:, html: page.steps.fetch(step.number - 1).html, css: rendered.css, line: step.line - 1,
          assets: rendered.assets.to_h { |name, file| [name.split("/").map { |part| URI.encode_uri_component(part) }.join("/"), LSP.uri(file)] } }
      end

      def symbols
        slides = @session.parsed_deck&.slides || []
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
                 when /\b(?:from|call)=(?:["'][^"']*|[\w-]*)\z/
                   tokens.select(&:definition).select { |t| t.kind == :element }.map(&:name) + layouts.flat_map(&:keys)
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
