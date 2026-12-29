# frozen_string_literal: true

require "json"
require "nokogiri"
require "psych"

module Suada
  module Migration
    # Rewrites what has an equivalent and leaves the rest, which check and lint then report.
    module Marp
      IMAGE = /(?<open>\[)?!\[(?<alt>[^\]\n]*)\]\((?<src>[^()\s]+)(?<title>\s+"[^"\n]*")?\)(?(<open>)(?<link>\]\([^()\n]*\)))/
      FIGURE = /#{IMAGE}(?:\{[^}\n]*\})?/
      SIZE = /\A(w|width|h|height):(?:(\d+(?:\.\d+)?)(px|%)?|auto)\z/
      SIDE = /\A(left|right)(?::(\d+)(?:\.\d+)?%|:\S+)?\z/
      CODE = /(?<code>`+)(?!`)[^\n]*?(?<!`)\k<code>(?!`)/
      # Images inside code and comments are not on the slide.
      IMAGE_OR_SKIPPED = /#{CODE}|<!--.*?-->|#{IMAGE}/m
      COMMENT = /<!--(?<body>.*?)-->[ \t]*\n?/m
      CLASSES = %w[lead invert].freeze
      # The backgrounds of the built-in themes: dark, then light.
      INVERTED = { true => "#171a20", false => "#faf9f5" }.freeze
      FONT_SIZE = /(<style scoped>.*?)\bsection\s*\{\s*font-size:\s*(\d+)px\s*;?\s*\}[ \t]*\n?(.*?<\/style>)/m
      URL = /\Aurl\((.+)\)\z/
      STYLE = %r{<style\b[^>]*>.*?</style\s*>[ \t]*\n?}mi
      DECK = %w[marp theme size headingDivider header footer title author description lang math].freeze
      LOCAL = /\A(?:_\w+|class|paginate|color|style|transition|background\w+)\z/
      DIRECTIVE = /\A\s*(_?)(class|paginate|backgroundImage|backgroundColor)\s*:\s*(.*?)\s*\z/

      def self.convert(text)
        lines, body = split_head(text)
        head = entries(lines)
        # A name that starts with _ belongs to the first slide.
        first = head.select { |name, _| name.match?(/\A_(?:class|paginate|backgroundImage|backgroundColor)\z/) }
        body = ["<!--\n", *first.map { |name, value| "#{name}: #{value.split.join(' ')}\n" }, "-->\n", *body] unless first.empty?
        classes = head["class"].to_s.split & CLASSES
        image = head["backgroundImage"].to_s.delete(%q("'))[URL, 1]
        state = { "class" => classes.join(" "), "paginate" => head["paginate"], "backgroundImage" => image,
                  "backgroundColor" => Colors.hex(head["backgroundColor"].to_s), "dark" => ("true" if classes.include?("invert")) }.compact
        # One setting hides both the footer and the number, so a deck with a footer keeps the number.
        state["footer"] = "true" unless head.values_at("header", "footer").join.empty?
        levels = head["headingDivider"].to_s.split(/\D+/).map(&:to_i)
        # One number includes the larger headings. A list names each level.
        levels = (1..levels.first.to_i).to_a unless lines.join.match?(/^headingDivider\s*:\s*(?:\[|-)/)
        slides = split_slides(divide(body, levels)).map { |lines, code, stars| slide(lines, code, stars, state) }
        numbered = slides.any? { |_, _, number| number }
        text = slides.map do |settings, content, number|
          settings = settings.merge(footer: false) if numbered && !number && !state["footer"]
          [("<!-- #{JSON.generate(settings)} -->\n" unless settings.empty?), content].join
        end.join("\n---\n\n")
        "---\n#{settings(head, state, numbered).join}---\n\n#{text}"
      end

      def self.split_head(text)
        lines = text.lines
        finish = lines.drop(1).index { |line| line.strip == "---" } if lines.first&.strip == "---"
        head, body = finish ? [lines[1..finish].to_a, lines.drop(finish + 2)] : [[], lines]
        comment = /\A\s*#{COMMENT}/.match(body.join)
        return [head, body] unless comment

        # Marp also reads these settings from a comment.
        rows = "#{comment[:body].to_s.strip}\n".lines.slice_when { |_, line| line.match?(/\A[\w-]+\s*:/) }.to_a
        names = rows.map { |row| row.first.to_s[/\A([\w-]+)\s*:/, 1].to_s }
        return [head, body] unless names.intersect?(DECK) && names.all? { |name| DECK.include?(name) || LOCAL.match?(name) }

        deck = rows.zip(names).filter_map { |row, name| row if DECK.include?(name) }
        rest = (rows - deck).join
        [head + deck.flatten, "#{"<!--\n#{rest}-->\n" unless rest.empty?}#{comment.post_match}".lines]
      end
      private_class_method :split_head

      # Marp accepts values that YAML does not, such as an image or a color without quotes.
      def self.entries(lines)
        lines.slice_when { |_, line| line.match?(/\A[\w-]+\s*:/) }.filter_map do |entry|
          name, value = entry.join.match(/\A([\w-]+)\s*:(.*)\z/m)&.captures
          [name, scalar(value.to_s)] if name
        end.to_h
      end
      private_class_method :entries

      def self.scalar(text)
        raw = text.strip
        document = Psych.parse("a:#{text}") unless raw.start_with?("#", "!")
        node = document.root&.children&.last if document
        case node
        when Psych::Nodes::Scalar then node.value
        when Psych::Nodes::Sequence then node.children.filter_map { |item| item.value if item.is_a?(Psych::Nodes::Scalar) }.join(" ")
        else raw
        end
      rescue Psych::SyntaxError
        text.strip[/\A(['"])(.*)\1\z/m, 2] || text.strip
      end
      private_class_method :scalar

      # Marp ignores the names that it does not know, and its styles and themes have no meaning here.
      def self.settings(head, state, numbered)
        notes = head.values_at("header", "footer").compact
        rows = head.slice("title", "author", "description", "lang")
        rows["theme"] = state["dark"] ? "dark" : "light" if state["dark"] || head["theme"]
        rows["aspect_ratio"] = head["size"].to_s.sub(/\A4k\z/i, "16:9") if head["size"].to_s.match?(/\A(?:16:9|4:3|4k)\z/i)
        rows["logo"] = notes.join(" ")[IMAGE, :src].to_s
        rows["footer"] = notes.map { |note| plain(note) }.reject(&:empty?).join(" · ")
        rows["page_numbers"] = "true" if numbered
        # Marp shows every line break of the source.
        rows["breaks"] = head.fetch("breaks", "true")
        rows.reject { |_, value| value.to_s.strip.empty? }.map { |name, value| "#{name}: #{value.to_s.match?(%r{\A[\w./-]+\z}) ? value : JSON.generate(value)}\n" }
      end
      private_class_method :settings

      def self.unescape(text) = Nokogiri::HTML5.fragment(text).text.tr("\u00A0", " ")

      # The footer shows its text without Markdown.
      def self.plain(text)
        unescape(text.gsub(IMAGE, "").gsub(/\[([^\]\n]*)\]\([^()\n]*\)/, '\1').gsub(%r{</?[A-Za-z][^>\n]*>}, " ").gsub(/\*\*|__|[*`]/, "")).split.join(" ")
      end
      private_class_method :plain

      # Writes the breaks that Marp adds before headings of these levels.
      def self.divide(lines, levels)
        return lines if levels.empty?

        filled = false
        starts = Commonmarker.parse(lines.join.encode("UTF-8"), options: { extension: Parser::EXTENSIONS }).filter_map do |node|
          index = node.source_position[:start_line] - 1
          start = index if filled && node.type == :heading && levels.include?(node.header_level)
          filled = node.type != :thematic_break && (filled || node.type != :html_block)
          start
        end
        lines.each_with_index.flat_map { |line, index| starts.include?(index) ? ["\n", "---\n", "\n", line] : [line] }
      end
      private_class_method :divide

      # Returns the lines of each slide, which of them are code, and whether its lists use the marker of a fragmented list.
      def self.split_slides(lines)
        breaks = [] #: Array[Integer]
        code = [] #: Array[Integer]
        lists = {} #: Hash[Integer, bool]
        Commonmarker.parse(lines.join.encode("UTF-8"), options: { extension: Parser::EXTENSIONS }).each do |node|
          index = node.source_position[:start_line] - 1
          breaks << index if node.type == :thematic_break
          lists[index] = lines.fetch(index).lstrip.start_with?("*") if node.type == :list
          node.walk { |child| code.concat(((child.source_position[:start_line] - 1)...child.source_position[:end_line]).to_a) if child.type == :code_block }
        end
        [-1, *breaks].zip([*breaks, lines.size]).map do |before, after|
          range = (before + 1)...after
          stars = lists.select { |line, _| range.cover?(line) }.values
          [lines[range].to_a, range.map { |index| code.include?(index) }, !stars.empty? && stars.all?]
        end
      end
      private_class_method :split_slides

      def self.slide(lines, code, stars, state)
        settings = {} #: settings
        local = {} #: Hash[String, String]
        parts = lines.zip(code).chunk_while { |a, b| a[1] == b[1] }.map do |rows|
          text = rows.map(&:first).join
          rows.dig(0, 1) ? [text, true] : [font_size(directives(text, local, state), settings).gsub(STYLE, ""), false]
        end #: Array[[String, bool]]
        prose = parts.filter_map { |text, inside| text unless inside }.join
        backgrounds = prose.gsub(IMAGE_OR_SKIPPED).map { Regexp.last_match || raise }.select { |match| match[:src] && background?(match) }
        # A slide has one background, so several of them stay for the writer to choose from.
        only = backgrounds.first if backgrounds.one?
        text = parts.map { |part, inside| inside ? part : images(part, only).gsub(/\n{3,}/, "\n\n") }.join.strip.encode("UTF-8")
        columns = Html.columns(text) unless only
        if columns
          settings[:layout] = "columns"
          text = columns
        elsif parts.any? { |part, inside| !inside && part.match?(Html::NEEDED) }
          text = Html.new(text).markdown
        end
        titled = Commonmarker.parse(text, options: { extension: Parser::EXTENSIONS }).any? { |node| node.type == :heading }
        image = local["backgroundImage"] || state["backgroundImage"]
        background = image == "none" ? nil : image
        background ||= local["backgroundColor"] || state["backgroundColor"]
        settings[:background] = background if background
        classes = local.fetch("class", state["class"]).to_s.split
        inverted = classes.include?("invert")
        settings[:layout] ||= "center" if classes.include?("lead")
        if only
          source = only[:src].to_s
          side, share = only[:alt].to_s.split.filter_map { |word| word.match(SIDE)&.captures }.first
          if side
            settings[:layout] = "columns"
            part = share.to_i
            if part.between?(1, 99) && part != 50
              widths = [100 - part, part].map { |size| size / part.gcd(100) }
              settings[:widths] = (side == "left" ? widths.reverse : widths).join(":")
            end
            text = columns(text, side, source)
          else
            settings[:background] = source
            # Half the brightness is 50% or .5.
            settings[:dim] = true if photo?(source) && only[:alt].to_s.match?(/(?:\A|\s)brightness:(?:0?\.\d+|\d{1,2}%|0)(?:\s|\z)/)
          end
        end
        if inverted != state.key?("dark")
          # White text on a photo needs a dark photo.
          settings[:dim] = true if inverted && settings[:background] && photo?(settings[:background])
          settings[:background] ||= INVERTED.fetch(inverted)
        end
        settings[:layout] ||= "untitled" unless titled
        settings[:reveal] = true if stars
        text = arrange([text], settings).first
        [settings, "#{text}\n", !["", "false", "hide", "skip"].include?(local.fetch("paginate", state["paginate"]).to_s)]
      end
      private_class_method :slide

      def self.images(text, only)
        text.gsub(IMAGE_OR_SKIPPED) do |found|
          match = Regexp.last_match || raise
          match[:src] ? image(match, only) : found
        end
      end
      private_class_method :images

      def self.font_size(text, settings)
        text.sub(FONT_SIZE) do |style|
          before, size, after = Regexp.last_match(1).to_s, Regexp.last_match(2).to_i, Regexp.last_match(3).to_s
          next style unless size.between?(12, 200)

          settings[:font_size] = size
          rest = before + after
          rest.match?(/\A<style scoped>\s*<\/style>\z/) ? "" : rest
        end
      end
      private_class_method :font_size

      # Text, code and images in this order fit the usual layouts, which also have a slot for text at the end.
      def self.arrange(steps, settings)
        return steps if settings[:layout] == "columns"

        orders = steps.map { |text| order(text) }
        center = settings[:layout] == "center"
        # Text would jump between two slots if a later step adds a block of code or an image below it.
        moved = steps.one? || (center && orders.fetch(-1).count(&:positive?) < 2) ? steps.map { |text| below(text) } : steps
        # Text at the end has left the order if it has a slot of its own now.
        orders = orders.map { |ranks| ranks.reverse.drop_while(&:zero?).reverse } if moved != steps
        return moved if center || orders.all? { |ranks| ranks == ranks.sort }

        settings[:layout] = "stack"
        steps
      end

      # Returns 0 for text, 1 for code and 2 for an image, for each block below the title.
      def self.order(text)
        lines = text.lines
        nodes = Commonmarker.parse(text, options: { extension: Parser::EXTENSIONS }).reject { |node| %i[html_block footnote_definition].include?(node.type) }
        title = nodes.select { |node| node.type == :heading }.min_by(&:header_level)
        nodes.reject { |node| node == title }.map do |node|
          next 1 if node.type == :code_block

          node.type == :paragraph && lines[(node.source_position[:start_line] - 1)...node.source_position[:end_line]].to_a.join.gsub(FIGURE, "").strip.empty? ? 2 : 0
        end
      end
      private_class_method :order

      # Marp keeps the order of the source. The layouts of Suada show text above code and images unless it is in this slot.
      def self.below(text)
        lines = text.lines
        nodes = Commonmarker.parse(text, options: { extension: Parser::EXTENSIONS }).to_a
        last = nodes.rindex do |node|
          node.type == :code_block || (node.type == :paragraph && lines[(node.source_position[:start_line] - 1)...node.source_position[:end_line]].to_a.join.gsub(FIGURE, "").strip.empty?)
        end
        after = nodes.drop(last ? last + 1 : nodes.size).reject { |node| node.type == :footnote_definition }
        # The first of the largest headings is the title of the slide.
        title = nodes.select { |node| node.type == :heading }.min_by(&:header_level)
        return text if after.all? { |node| node.type == :html_block } || after.any?(title)

        range = (after.first.source_position[:start_line] - 1)...after.last.source_position[:end_line]
        [lines[0...range.begin], group("below", lines[range].to_a.join.chomp), "\n", lines[range.end..]].join.strip
      end

      def self.directives(text, local, state)
        text.gsub(/#{CODE}|<!--\s*fit\s*-->[ \t]*/) { Regexp.last_match(:code) ? Regexp.last_match(0).to_s : "" }.gsub(/#{CODE}|#{COMMENT}/) do |comment|
          next comment if Regexp.last_match(:code)

          body = Regexp.last_match(:body).to_s.lines
          kept = body.reject do |line|
            match = DIRECTIVE.match(line)
            next false unless match

            name, value = match[2].to_s, match[3].to_s.delete(%q("'))
            value = value[URL, 1] if name == "backgroundImage" && value != "none"
            # The other classes belong to CSS that the new deck does not have.
            value = (value.to_s.split & CLASSES).join(" ") if name == "class"
            next false unless value
            value = Colors.hex(value) if name == "backgroundColor"
            unless value
              state.delete(name) if match[1] == ""
              next false
            end
            next false if name == "paginate" && value == "false" && state["footer"]

            local[name] = value
            state[name] = value if match[1] == ""
            true
          end
          next comment if kept == body

          kept.join.strip.empty? ? "" : "<!--#{kept.join}-->\n"
        end
      end
      private_class_method :directives

      def self.photo?(background) = !Parser::PageSettings::COLOR.match?(background)
      private_class_method :photo?

      def self.background?(match) = match[:alt].to_s.split.include?("bg")
      private_class_method :background?

      def self.image(match, only)
        return only ? "" : match[0].to_s if background?(match)

        sizes, words = match[:alt].to_s.split(/ /).partition { |word| SIZE.match?(word) }
        return match[0].to_s if sizes.empty?

        attributes = sizes.filter_map do |word|
          name, number, unit = SIZE.match(word)&.captures
          "#{name.to_s.start_with?('w') ? 'width' : 'height'}=#{number}#{unit || 'px'}" if number
        end
        braces = "{#{attributes.join(' ')}}" unless attributes.empty?
        "#{match[:open]}![#{words.join(' ')}](#{match[:src]}#{match[:title]})#{match[:link]}#{braces}"
      end
      private_class_method :image

      def self.columns(text, side, source)
        heading, rest = text.match?(/\A\#{1,6}\s/) ? text.split("\n", 2) : [nil, text]
        slots = { "left" => rest.to_s.strip, "right" => "![](#{source})" }
        slots = { "left" => slots["right"], "right" => slots["left"] } if side == "left"
        [heading, *slots.reject { |_, content| content.to_s.empty? }.map { |name, content| group(name, content) }].compact.join("\n\n")
      end

      # Raw HTML ends at an empty line, so that check reports the tag and not the group.
      def self.group(name, content) = "::: {slot=#{name}}\n#{content}\n#{"\n" if content.to_s.match?(/(?<!--)>\z/)}:::"
    end
  end
end
