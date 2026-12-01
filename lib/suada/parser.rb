# frozen_string_literal: true

require_relative "frontmatter"
require_relative "parser/block_classifier"
require_relative "parser/slot_fence"
require_relative "parser/step_splitter"

module Suada
  module Deck
    class Parsed < Data.define(:path, :settings, :slides)
      private_class_method :new, :[]

      def self.parse(source, settings = Frontmatter.parse(source))
        parser = Parser.new(source, settings)
        slides = parser.slides
        new(source.path, settings, slides)
      end
    end
  end

  class Parser
    Step = Data.define(:number, :line, :fragments, :callouts, :attrs) do
      def carried = fragments.take_while { |part| part.line < line }
    end
    Slide = Data.define(:key, :number, :line, :steps, :notes, :settings) do
      def fragments = steps.first.fragments
    end
    EXTENSIONS = { header_ids: nil, table: true, autolink: true, strikethrough: true, footnotes: true }.freeze

    def self.parse(path = "deck.md") = Deck::Parsed.parse(Source.read(path))

    def initialize(source, settings)
      @source = source
      @settings = settings
      @options = { extension: EXTENSIONS, render: { hardbreaks: settings.fetch(:breaks), unsafe: false } }
      @classifier = BlockClassifier.new(source, @options)
    end

    def slides
      marker = @source.lines.index { |line| line.match?(/[\u{F0001}-\u{F0003}]/) }
      fail_at(marker + 1, "reserved motion marker in source", "remove the private-use character") if marker
      first = @settings.fetch(:body_start_line)
      lines = @source.lines.drop(first - 1)
      doc = Commonmarker.parse(lines.join, options: @options)
      protected_lines = protected_markdown(doc, first)
      boundaries = doc.filter_map { |node| node.source_position[:start_line] - 1 if node.type == :thematic_break }
      result = []
      start = 0
      [*boundaries, lines.length].each do |finish|
        range = lines[start...finish]
        unless range.all? { |line| line.strip.empty? }
          result << parse_slide(range, first + start, result.size + 1, protected_lines)
        end
        start = finish + 1
      end
      result.reject! { |slide| slide.settings[:draft] }
      fail_at(first, "deck has no visible slides", "add a slide or remove its draft setting") if result.empty?
      validate_keys(result)
      sections(result)
      result
    end

    private

    def protected_markdown(doc, first)
      protected_lines = Set.new
      doc.walk do |node|
        next unless %i[code_block html_block].include?(node.type)
        from, to = node.source_position.values_at(:start_line, :end_line)
        protected_lines.merge((first + from - 1)..(first + to - 1))
      end
      protected_lines
    end

    def parse_slide(lines, first, number, protected_lines)
      steps = []
      notes = []
      page = {}
      line = first + lines.index { |item| !item.strip.empty? }
      step_number = nil
      fragments = []
      StepSplitter.each(lines, first, protected_lines, @source.path) do |chunk, start, n, attrs|
        step_number = n
        if chunk.all? { |item| item.strip.empty? }
          fail_at(n == 1 ? start : start - 1, "empty step", "add content or remove the +++ separator")
        end
        fragments = []
        callouts = []
        parse_step(chunk, start, protected_lines, n, fragments, page, notes, callouts)
        fragments = carry(steps.last.fragments, fragments) if attrs[:carry]
        steps << Step.new(n, start + chunk.index { |item| !item.strip.empty? }, fragments, callouts, attrs)
      end
      key = page[:key] || inferred_key(steps.first.fragments, number)
      Slide.new(key, number, line, steps, notes.join("\n\n"), page)
    rescue BuildError => e
      key = page[:key] || inferred_key(steps.first&.fragments || fragments, number)
      raise e.with_slide(number, key, e.step_number || (step_number if step_number.to_i > 1 || e.kind == :motion))
    end

    def carry(previous, fresh)
      title = Fragment.title(fresh)
      replaced = fresh.map { |part| Fragment.destination(part, title) }.to_set
      old_title = Fragment.title(previous)
      inherited = previous.filter_map do |part|
        slot = Fragment.destination(part, old_title)
        next if replaced.include?(slot)

        # The next step's heading hierarchy must not promote an inherited body heading to title.
        part.kind == :heading && slot == "body" ? Fragment::SlotGroup.new(part.line, slot, [part]) : part
      end
      inherited + fresh
    end

    def parse_step(lines, first, protected_lines, number, fragments, page, notes, callouts)
      SlotFence.split(lines, first, protected_lines, @source.path).each do |segment|
        nodes = Commonmarker.parse(segment.text, options: @options)
        if segment.attrs.key?(:call)
          callouts << parse_callout(segment, nodes)
          next
        end
        children = segment.slot ? [] : fragments
        nodes.each do |node|
          value = @classifier.classify(node, segment.line - 1)
          case value
          when Hash
            position = segment.line + node.source_position[:start_line] - 1
            fail_at(position, "page settings inside a slot group", "move the page settings outside the slot group") if segment.slot
            fail_at(position, "page settings outside the first step", "move the settings to the first step") unless number == 1
            fail_at(position, "duplicate page settings", "combine the settings in a single comment") unless page.empty?
            page.merge!(value, line: position)
          when String
            notes << value unless value.empty?
          else
            children << value
          end
        end
        fragments << Fragment::SlotGroup.new(segment.line - 1, segment.slot, children) if segment.slot
      end
    end

    def parse_callout(segment, nodes)
      line = segment.line - 1
      if nodes.one? && nodes.first.type == :paragraph
        part = @classifier.classify(nodes.first, line)
        if part.kind == :paragraph
          html = part.html.delete_prefix("<p>").delete_suffix("</p>\n")
          return Fragment::Callout.new(line, segment.attrs.fetch(:call), segment.attrs[:tone], segment.attrs.fetch(:below, false), html)
        end
      end
      fail_at(line, "a callout requires one paragraph", "write a single paragraph between the callout fences")
    end

    def inferred_key(fragments, number)
      heading = fragments.flat_map { |f| f.kind == :slot_group ? f.children : [f] }.find { |f| f.kind == :heading }
      slug = heading&.text.to_s.downcase(:ascii).gsub(/[^a-z0-9]+/, "-").delete_prefix("-").delete_suffix("-")
      slug.empty? ? "slide-#{number}" : slug
    end

    def validate_keys(slides)
      seen = Set.new
      slides.each do |slide|
        next if seen.add?(slide.key)

        help = slide.settings[:key] ? "give the slide a unique key" : "set a unique explicit key on this slide"
        line = slide.settings[:line] || slide.line
        fail_at(line, "duplicate slide key '#{slide.key}'", help, slide)
      end
    end

    def sections(slides)
      entries = []
      slides.each_with_index do |slide, index|
        next unless slide.settings[:section]
        if entries.empty? && index.positive?
          fail_at(slide.line, "the first slide must start a section", "add section and time to the first slide", slide)
        end
        entries.last["end"] = index - 1 unless entries.empty?
        entries << { "name" => slide.settings[:section], "plannedMs" => slide.settings.fetch(:time),
                     "start" => index, "end" => slides.size - 1 }
      end
      @settings[:sections] = entries
      return if entries.empty?

      total = entries.sum { |entry| entry.fetch("plannedMs") }
      if @settings[:time] && @settings[:time] != total
        fail_at(@settings[:lines].fetch(:time), "section total does not match deck time",
                "make the section durations add up to the deck time")
      end
      @settings[:time] = total
    end

    def fail_at(line, message, help, slide = nil)
      raise BuildError.new(kind: :parse, file: @source.path, line:, message:, help:, slide_number: slide&.number, slide_key: slide&.key)
    end
  end
end
