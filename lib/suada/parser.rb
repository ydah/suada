# frozen_string_literal: true

require_relative "frontmatter"
require_relative "components"
require_relative "parser/block_classifier"
require_relative "parser/slot_fence"
require_relative "parser/footnotes"
require_relative "parser/step_splitter"
require_relative "parser/source_lines"
require_relative "parser/reveal"

module Suada
  class Parser
    class Step < Data.define(:number, :line, :fragments, :callouts, :attrs)
      def carried = fragments.take_while { |part| part.line < line }
    end
    class Note < Data.define(:body, :line, :step)
      def initialize(body:, line:, step: 1) = super

      def text = body.strip
    end
    class Slide < Data.define(:key, :number, :line, :steps, :speaker_notes, :settings, :footnotes)
      def fragments = steps.first.fragments
      def notes = speaker_notes.map(&:text).join("\n\n")
    end
    CachedSlide = Data.define(:offset, :text, :slide)
    # Commonmarker 2 and 3 have different defaults, so name every option that matters.
    EXTENSIONS = { header_ids: nil, table: true, autolink: true, strikethrough: true, footnotes: true, math_dollars: true, alerts: true, highlight: true,
                   cjk_friendly_emphasis: true, description_lists: true, tasklist: true, shortcodes: true }.freeze

    # Code and comments come first, because their dollars start no formula. A formula ends before the next dollars or separator.
    FORMULA = /^[ \t>]*(?<fence>`{3,}|~{3,}).*?(?:^[ \t>]*\k<fence>|\z)|<!--.*?(?:-->|\z)|^(?<lead>[ >]*)\$\$[ \t]*\n(?<body>(?:(?!-{3}|\+{3}|:{3}|`{3}|~{3})(?>\k<lead>|(?=[ \t>]*$))(?:(?!\$\$)[^\n])*+\n)++)\k<lead>\$\$[ \t]*$/m
    # Markdown reads these lines as a list, a quote, a heading or the end of a paragraph, also inside a formula.
    CUTS = /^ {0,3}(?:(?:[-+*]|\#{1,6}|\d{1,9}[.)])(?:[ \t]|$)|>|=+[ \t]*$|-+[ \t]*$)|^[ \t]*$/

    # Some signs look like markup to the parser: a single tilde, as in 10~20, and == between words, as in a==1.
    # Control characters of the same width stand for them while the parser reads the text again.
    def self.markdown(text, options)
      document = Commonmarker.parse(text, options:)
      return document unless text.match?(/(?<!~)~(?!~)|\w==\w/)

      source = text.b
      starts = source.each_line.reduce([0]) { |list, line| list << (list.last.to_i + line.bytesize) }
      until (signs = signs(document, source, starts)).empty?
        signs.each { |place, size| source[place, size] = source.byteslice(place, size).to_s.tr("~=", "\x1A\x1C") }
        document = Commonmarker.parse(source.dup.force_encoding(text.encoding), options:)
      end
      document.walk do |node|
        node.string_content = node.string_content.tr("\x1A\x1C", "~=") if node.type == :text && node.string_content.match?(/[\x1A\x1C]/)
      end
      document
    end

    def self.signs(document, source, starts)
      found = [] #: Array[[Integer, Integer]]
      document.walk do |node|
        next unless %i[strikethrough highlight].include?(node.type)

        position = node.source_position
        first = starts.fetch(position[:start_line] - 1) + position[:start_column] - 1
        last = starts.fetch(position[:end_line] - 1) + position[:end_column] - 1
        if node.type == :strikethrough
          found.push([first, 1], [last, 1]) if source[first, 2]&.match?(/~[^~]/) && source[last] == "~"
        elsif [first, last - 1].all? { |place| place.positive? && source[place - 1, 4]&.match?(/\w==\w/) }
          found.push([first, 2], [last - 1, 2])
        end
      end
      found
    end
    private_class_method :signs

    attr_reader :plugins, :moved

    def initialize(source, settings, plugins: nil, components: Components.new(source.path))
      @components = components
      @source = source
      @settings = settings
      @options = { extension: EXTENSIONS, render: { hardbreaks: settings.fetch(:breaks), unsafe: false, github_pre_lang: true, escaped_char_spans: true } }
      @plugins = plugins || Plugins.for(source.path, settings)
      unless @plugins.transitions.include?(settings.fetch(:transition))
        raise BuildError.plugin(source.path, settings.dig(:lines, :transition), "unknown transition '#{settings.fetch(:transition)}'")
      end
      @classifier = BlockClassifier.new(source, @options, @plugins, settings.fetch(:lang, "en"))
      @moved = {}
    end

    def slides(cache: nil, errors: Diagnostics::FailFast, chapters: [], files: {})
      result = parse_file(cache:, errors:)
      paths = {} #: Hash[Slide, String]
      paths.compare_by_identity
      chapters.each do |source|
        parts = chapter(source, result.last&.number.to_i, errors:)
        parts.each { |slide| paths[slide] = source.path }
        result.concat(parts)
      end
      result.reject! { |slide| slide.settings[:draft] }
      result = number_repeated_keys(result) { |slide, key| files[key] = paths.fetch(slide) if paths.key?(slide) }
      fail_at(@settings.fetch(:body_start_line), "deck has no visible slides", "add a slide or remove its draft setting") if result.empty? && errors.errors.empty?
      validate_keys(result, errors)
      errors.recover { sections(result) } unless result.empty?
      result
    end

    def chapter(source, offset = 0, errors: Diagnostics::FailFast)
      Parser.new(source, @settings.merge(body_start_line: 1), plugins: @plugins, components: @components).parse_file(offset:, errors:)
    end

    def sections(slides, settings = @settings)
      entries = [] #: Array[Manifest::section]
      timed = false
      slides.each_with_index do |slide, index|
        next unless slide.settings[:section]
        if entries.empty? && index.positive?
          fail_at(slide.line, "the first slide must start a section", "add section and time to the first slide", slide)
        end
        entries.last["end"] = index - 1 unless entries.empty?
        if entries.any? && slide.settings.key?(:time) != timed
          fail_at(slide.line, "only some sections have a time", "add time to every section or to none", slide)
        end
        timed = slide.settings.key?(:time)
        entries << { "name" => slide.settings[:section], "plannedMs" => slide.settings.fetch(:time, 0),
                     "start" => index, "end" => slides.size - 1 }
      end
      settings[:sections] = entries
      return unless timed

      total = entries.sum { |entry| entry.fetch("plannedMs") }
      if settings[:time] && settings[:time] != total
        planned, sum = [settings[:time], total].map do |ms|
          minutes, seconds = (ms / 1000).divmod(60)
          "#{"#{minutes}m" unless minutes.zero?}#{"#{seconds}s" unless seconds.zero?}"
        end
        fail_at(settings[:lines].fetch(:time), "section total #{sum} does not match deck time #{planned}",
                "make the section durations add up to the deck time")
      end
      settings[:time] = total
    end

    protected

    def parse_file(cache: nil, errors: Diagnostics::FailFast, offset: 0)
      first = @settings.fetch(:body_start_line)
      marker = @source.lines.take(first - 1).index { |line| line.match?(InlineSpans::RESERVED) }
      fail_at(marker + 1, "reserved motion marker in source", "remove the private-use character") if marker
      lines = @source.lines.drop(first - 1)
      fail_at(first, "deck has no visible slides", "add a slide or remove its draft setting") if lines.empty?

      markdown = lines.join
      doc = Parser.markdown(fence_formulas(markdown), @options)
      suspect = markdown.match?(InlineSpans::RESERVED)
      boundaries = [] #: Array[Integer]
      blocks = [[]] #: Array[Array[Commonmarker::Node]]
      doc.each do |node|
        next blocks.fetch(-1) << node unless node.type == :thematic_break

        boundaries << (node.source_position[:start_line] - 1)
        blocks << []
      end
      result = [] #: Array[Slide]
      start = 0
      number = offset
      [*boundaries, lines.length].zip(blocks) do |finish, nodes|
        range = lines[start...finish].to_a
        unless range.all? { |line| line.strip.empty? }
          number += 1
          offset = first + start
          text = range.join if cache
          saved = cache[number] if cache
          begin
            if suspect && (reserved = range.index { |line| line.match?(InlineSpans::RESERVED) })
              raise BuildError.new(kind: :parse, file: @source.path, line: offset + reserved, slide_number: number,
                                   message: "reserved motion marker in source", help: "remove the private-use character")
            end
            if saved && saved.text == text
              slide = saved.slide
              if offset != saved.offset
                @moved[number] = slide
                slide = SourceLines.slide(slide, offset - saved.offset)
              end
            else
              slide = reveal(parse_slide(range, offset, number, protected_markdown(nodes || raise, first)))
            end
            cache[number] = CachedSlide.new(offset, text, slide) if cache && text
            result << expand_structures(slide)
          rescue BuildError => error
            errors.add(error)
            break if errors.errors.size >= Diagnostics::Collection::LIMIT
          end
        end
        start = finish + 1
      end
      cache&.delete_if { |index, _| index > number }
      result
    end

    private

    # Keeps the number of lines.
    def fence_formulas(markdown)
      return markdown unless markdown.include?("$$")

      markdown.gsub(FORMULA) do |found|
        match = Regexp.last_match || raise
        lead = match[:lead].to_s
        body = match[:body]
        next found unless body && body.gsub(/^#{lead}/, "").match?(CUTS) && (lead.size < 4 || lead.include?(">") || listed?(match.pre_match, lead.size))

        "#{lead}```math\n#{body}#{lead}```"
      end
    end

    # Four spaces start a code block outside of a list.
    def listed?(text, indent)
      text.lines.reverse_each.find { |line| line.match?(/\A {0,#{indent - 1}}\S/) }.to_s.match?(/\A *(?:[-+*]|\d+[.)]) /)
    end

    def protected_markdown(blocks, first)
      protected_lines = Set.new
      blocks.each do |block|
        reject_open_fence(block, first) if block.type == :code_block
        block.walk do |node|
          next unless %i[code_block html_block math].include?(node.type)
          position = node.source_position
          from = position.fetch(:start_line)
          to = position.fetch(:end_line)
          protected_lines.merge((first + from - 1)..(first + to - 1))
        end
      end
      protected_lines
    end

    # Markdown ends an open code block at the next closing fence or at the end of the file, so it can hide the slides that follow.
    # A Markdown example can contain separators. It closes, and no other code block starts in it.
    def reject_open_fence(block, first)
      position = block.source_position
      from = position.fetch(:start_line)
      to = position.fetch(:end_line)
      opening, *rows = @source.lines[(first + from - 2)..(first + to - 2)].to_a
      fence = /\A {0,3}(`{3,}|~{3,})/.match(opening.to_s)&.[](1)
      separator = rows.index { |row| row.match?(/\A(?:-{3,}\s*$|\+{3}|:::)/) } if fence
      return unless fence && separator

      closed = rows.last.to_s.match?(/\A {0,3}#{fence}#{fence[0]}*\s*\z/)
      return if closed && rows.drop(separator).none? { |row| row.match?(/\A {0,3}#{fence}\s*[\w{]/) }

      fail_at(first + from - 1, "code block is not closed before the '#{rows.fetch(separator).strip}' on line #{first + from + separator}", "add a line with #{fence} after the code")
    end

    # Runs before the slide is cached, because a slide is rendered again when its object is new.
    def reveal(slide)
      slide.settings[:draft] ? slide : Reveal.expand(slide, @source.path)
    rescue BuildError => error
      raise error.with_slide(slide.number, slide.key)
    end

    def expand_structures(slide)
      return slide if slide.settings[:draft]

      steps = Structures.expand(slide, @source.path) { |part| @components.builtin?(part.name) }
      return slide if steps.equal?(slide.steps)

      @moved.delete(slide.number)
      slide.with(steps:)
    rescue BuildError => error
      raise error.with_slide(slide.number, slide.key)
    end

    def parse_slide(lines, first, number, protected_lines)
      steps = [] #: Array[Step]
      notes = [] #: Array[Note]
      page = {} #: settings
      line = first + (lines.index { |item| !item.strip.empty? } || raise)
      reject_yaml_settings(lines, line)
      step_number = nil
      fragments = [] #: Array[Fragment::part]
      footnotes = {} #: Footnotes::definitions
      blocks = Footnotes.parse(lines, first, protected_lines, @options) if lines.any? { |item| item.include?("[^") }
      StepSplitter.each(lines, first, protected_lines, @source.path, @plugins.transitions) do |chunk, start, n, attrs|
        step_number = n
        if chunk.all? { |item| item.strip.empty? }
          fail_at(n == 1 ? start : start - 1, "empty step", "add content or remove the +++ separator")
        end
        fragments = []
        callouts = [] #: Array[Fragment::Callout]
        segments = SlotFence.split(chunk, start, protected_lines, @source.path, @plugins.hooks.fetch(:directive).keys)
        parse_segments(segments, n, fragments, page, notes, callouts, blocks, first - 1, footnotes)
        fragments = carry(steps.fetch(-1).fragments, fragments) if attrs[:carry]
        steps << Step.new(n, start + (chunk.index { |item| !item.strip.empty? } || raise), fragments, callouts, attrs)
      end
      names = Set.new
      steps.each do |step|
        name = step.number == 1 ? page[:first_step] : step.attrs[:name]
        next unless name
        next if /\A[a-z][a-z0-9-]*\z/.match?(name) && names.add?(name)

        raise BuildError.new(kind: :parse, code: "SU0221", file: @source.path, line: step.line - 1, step_number: step.number,
                             message: "duplicate or invalid step name '#{name}'", help: "use a unique name matching [a-z][a-z0-9-]*")
      end
      key = page[:key] || inferred_key(steps.first.fragments, number)
      Slide.new(key, number, line, steps, notes.freeze, page, footnotes.freeze)
    rescue BuildError => e
      key = page&.[](:key) || inferred_key(steps&.first&.fragments || fragments.to_a, number)
      raise e.with_slide(number, key, e.step_number || (step_number if step_number.to_i > 1 || e.kind == :motion))
    end

    # Other tools put slide settings between two --- lines. Markdown would show them as a heading.
    def reject_yaml_settings(lines, line)
      block = /\A\s*((?:[a-z_]+:[^\n]*\n)+)-{3,}\s*$/.match(lines.join)&.[](1)
      return unless block

      settings = block.scan(/^([a-z_]+):[ \t]*["']?(.*?)["']?\s*$/).to_h.slice(*PageSettings::KEYS)
      return if settings.empty?

      settings = settings.transform_values { |value| value.match?(/\A(?:true|false|[1-9]\d*)\z/) ? JSON.parse(value) : value }
      fail_at(line, "slide settings must be JSON in an HTML comment", "write <!-- #{JSON.generate(settings)} --> in place of these lines and the --- below")
    end

    def carry(previous, fresh)
      title = Fragment.title(fresh)
      replaced = fresh.map { |part| Fragment.destination(part, title) }.to_set
      old_title = Fragment.title(previous)
      inherited = previous.filter_map do |part|
        slot = Fragment.destination(part, old_title)
        next if replaced.include?(slot)

        # The next step's heading hierarchy must not promote an inherited body heading to title.
        part.is_a?(Fragment::Heading) && slot == "body" ? Fragment::SlotGroup.new(part.line, slot, [part]) : part
      end
      inherited + fresh
    end

    def parse_segments(segments, number, fragments, page, notes, callouts, blocks, slide_offset, footnotes, grouped: false)
      segments.each do |segment|
        attrs = segment.attrs
        if (name = attrs[:plugin_directive])
          source = segment.children.map(&:text).join
          input = Plugins::Input.new(source, { value: attrs.fetch(:value) }, segment.line)
          fragments << @plugins.run(:directive, name, input, segment.line)
          next
        end
        if attrs[:call]
          child = segment.children.first
          nodes, offset = child ? segment_nodes(child, blocks, slide_offset) : [[], segment.line]
          callouts << parse_callout(segment, nodes, offset)
          next
        end
        if attrs[:use] || attrs[:slot]
          parts = [] #: Array[Fragment::part]
          parse_segments(segment.children, number, parts, page, notes, callouts, blocks, slide_offset, footnotes, grouped: true)
          children = parts.map do |part|
            raise "nested slot group" if part.is_a?(Fragment::SlotGroup)
            part
          end
          fragments << if attrs[:use]
                         Fragment::Component.new(line: segment.line, name: attrs.fetch(:use), key: attrs[:k], children:,
                                                 active: attrs[:active], variant: attrs[:variant], style: attrs[:style])
                       else
                         Fragment::SlotGroup.new(segment.line, attrs.fetch(:slot), children)
                       end
          next
        end
        nodes, offset = segment_nodes(segment, blocks, slide_offset)
        nodes.each do |node|
          if node.type == :footnote_definition
            id, definition = @classifier.footnote(node, offset)
            footnotes[id] = definition
            next
          end
          value = @classifier.classify(node, offset)
          case value
          when Hash
            position = offset + node.source_position[:start_line]
            fail_at(position, "page settings inside a slot group", "move the page settings outside the slot group") if grouped
            fail_at(position, "page settings outside the first step", "move the settings to the first step") unless number == 1
            fail_at(position, "duplicate page settings", "combine the settings in a single comment") unless page.empty?
            page.merge!(value, line: position)
          when Note
            notes << value.with(step: number) unless value.text.empty?
          when Array then fragments.concat(value)
          else
            fragments << value
          end
        end
      end
    end

    def segment_nodes(segment, blocks, slide_offset)
      return [Parser.markdown(fence_formulas(segment.text), @options).to_a, segment.line - 1] unless blocks

      lines = segment.line...(segment.line + segment.text.lines.size)
      [lines.flat_map { |line| blocks.fetch(line, []) }, slide_offset]
    end

    def parse_callout(segment, nodes, offset)
      line = segment.line
      first = nodes.first
      if nodes.one? && first && first.type == :paragraph
        part = @classifier.classify(first, offset)
        if part.is_a?(Fragment::Paragraph)
          html = part.html.delete_prefix("<p>").delete_suffix("</p>\n")
          return Fragment::Callout.new(line, segment.attrs.fetch(:call), segment.attrs[:tone], segment.attrs.fetch(:below, false), html)
        end
      end
      fail_at(line, "a callout requires one paragraph", "write a single paragraph between the callout fences")
    end

    def inferred_key(fragments, number)
      heading = fragments.flat_map { |part| part.is_a?(Fragment::SlotGroup) ? part.children : [part] }
                         .filter_map { |part| part if part.is_a?(Fragment::Heading) }.first
      slug = heading&.text.to_s.downcase(:ascii).gsub(/[^a-z0-9]+/, "-").delete_prefix("-").delete_suffix("-")
      slug.empty? ? "slide-#{number}" : slug
    end

    # Only later slides with a repeated inferred key change, so links to every other slide stay valid.
    def number_repeated_keys(slides)
      reserved = slides.to_set(&:key)
      used = slides.filter_map { |slide| slide.settings[:key] }.to_set
      slides.map do |slide|
        key = slide.key
        unless slide.settings[:key] || used.add?(key)
          number = 2
          number += 1 until reserved.add?("#{key}-#{number}")
          key = "#{key}-#{number}"
          @moved.delete(slide.number)
        end
        yield slide, key
        key == slide.key ? slide : slide.with(key:)
      end
    end

    def validate_keys(slides, errors)
      seen = Set.new
      slides.each do |slide|
        next if seen.add?(slide.key)

        line = slide.settings[:line] || slide.line
        error = BuildError.new(kind: :parse, file: @source.path, line:, slide_number: slide.number, slide_key: slide.key,
                               message: "duplicate slide key '#{slide.key}'", help: "give the slide a unique key")
        errors.add(error)
      end
    end

    def fail_at(line, message, help, slide = nil)
      raise BuildError.new(kind: :parse, file: @source.path, line:, message:, help:, slide_number: slide&.number, slide_key: slide&.key)
    end
  end
end
