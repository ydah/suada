# frozen_string_literal: true

require "json"

module Suada
  module Migration
    # Rewrites what has an equivalent and leaves the rest, which check and lint then report.
    module Marp
      IMAGE = /(?<open>\[)?!\[(?<alt>[^\]\n]*)\]\((?<src>[^()\s]+)(?<title>\s+"[^"\n]*")?\)(?(<open>)(?<link>\]\([^()\n]*\)))/
      FIGURE = /#{IMAGE}(?:\{[^}\n]*\})?/
      SIZE = /\A(w|width|h|height):(?:(\d+(?:\.\d+)?)(px|%)?|auto)\z/
      SIDE = /\A(left|right)(?::(\d+)(?:\.\d+)?%|:\S+)?\z/
      COMMENT = /<!--(.*?)-->[ \t]*\n?/m
      CLASSES = %w[lead invert].freeze
      # The backgrounds of the built-in themes: dark, then light.
      INVERTED = { true => "#171a20", false => "#faf9f5" }.freeze
      FONT_SIZE = /(<style scoped>.*?)\bsection\s*\{\s*font-size:\s*(\d+)px\s*;?\s*\}[ \t]*\n?(.*?<\/style>)/m
      DIRECTIVE = /\A\s*(_?)(class|paginate|backgroundImage|backgroundColor)\s*:\s*(.*?)\s*\z/

      def self.convert(text)
        head, body = split_head(text)
        head = head.reject.with_index { |line, index| line.match?(/\A\w+:\s*\z/) && !head[index + 1].to_s.match?(/\A[ \t-]/) }
        # A name that starts with _ belongs to the first slide.
        first, head = head.partition { |line| line.match?(/\A_(?:class|paginate|backgroundImage|backgroundColor):/) }
        body = ["<!--\n", *first, "-->\n", *body] unless first.empty?
        state = {} #: Hash[String, String]
        head.reject! { |line| state["class"] = Regexp.last_match(1).to_s if line =~ /\Aclass:\s*["']?((?:lead|invert)(?:\s+(?:lead|invert))?)["']?\s*\z/ }
        state["dark"] = "true" if state["class"].to_s.split.include?("invert")
        head.reject! { |line| state["backgroundColor"] = Regexp.last_match(1).to_s if line =~ /\AbackgroundColor:\s*["']?(#(?:\h{3}|\h{6}))["']?\s*\z/ }
        head.reject! { |line| state["paginate"] = Regexp.last_match(1).to_s if line =~ /\Apaginate:\s*(\w+)\s*\z/ }
        # One setting hides both the footer and the number, so a deck with a footer keeps the number.
        state["footer"] = "true" if head.any? { |line| line.start_with?("footer:") }
        slides = split_slides(body).map { |lines, code, stars| slide(lines, code, stars, state) }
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
        finish ? [lines[1..finish].to_a, lines.drop(finish + 2)] : [[], lines]
      end
      private_class_method :split_head

      def self.settings(head, state, numbered)
        lines = head.reject { |line| line.match?(/\A(?:marp|math):|\A\s*\z/) }
        lines = lines.map do |line|
          line.sub(/\Atheme:\s*["']?(?:default|gaia|uncover)["']?[ \t]*$/, "theme: #{state['dark'] ? 'dark' : 'light'}")
              .sub(/\Afooter:\s*["']?!\[[^\]]*\]\(([^()\s]+)\)["']?[ \t]*$/, 'logo: \1')
              .sub(/\Asize:\s*["']?(16:9|4:3|4K)["']?[ \t]*$/i) { %(aspect_ratio: "#{Regexp.last_match(1).to_s.sub(/4k/i, '16:9')}") }
        end
        lines << "theme: dark\n" if state["dark"] && lines.none? { |line| line.start_with?("theme:") }
        lines << "page_numbers: true\n" if numbered
        # Marp shows every line break of the source.
        lines << "breaks: true\n" unless lines.any? { |line| line.start_with?("breaks:") }
        lines
      end
      private_class_method :settings

      # Returns the lines of each slide, which of them are code, and whether its lists use the marker of a fragmented list.
      def self.split_slides(lines)
        breaks = [] #: Array[Integer]
        code = [] #: Array[Integer]
        lists = {} #: Hash[Integer, bool]
        Commonmarker.parse(lines.join, options: { extension: Parser::EXTENSIONS }).each do |node|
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
          rows.dig(0, 1) ? [text, true] : [font_size(directives(text, local, state), settings), false]
        end #: Array[[String, bool]]
        prose = parts.filter_map { |text, inside| text unless inside }.join
        backgrounds = prose.gsub(IMAGE).map { Regexp.last_match || raise }.select { |match| background?(match) }
        # A slide has one background, so several of them stay for the writer to choose from.
        only = backgrounds.first if backgrounds.one?
        text = parts.map { |part, inside| inside ? part : part.gsub(IMAGE) { image(Regexp.last_match || raise, only) }.gsub(/\n{3,}/, "\n\n") }.join.strip.encode("UTF-8")
        titled = Commonmarker.parse(text, options: { extension: Parser::EXTENSIONS }).any? { |node| node.type == :heading }
        background = local["backgroundImage"] || local["backgroundColor"] || state["backgroundColor"]
        settings[:background] = background if background
        classes = local.fetch("class", state["class"]).to_s.split
        inverted = classes.include?("invert")
        settings[:layout] = "center" if classes.include?("lead")
        if only
          source = only[:src].to_s
          side, share = only[:alt].to_s.split.filter_map { |word| word.match(SIDE)&.captures }.first
          if side
            settings[:layout] = "columns"
            image = share.to_i
            if image.between?(1, 99) && image != 50
              widths = [100 - image, image].map { |part| part / image.gcd(100) }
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
        text = below(text) unless settings[:layout] == "columns"
        [settings, "#{text}\n", !["", "false"].include?(local.fetch("paginate", state["paginate"]).to_s)]
      end
      private_class_method :slide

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
        text.gsub(/<!--\s*fit\s*-->[ \t]*/, "").gsub(COMMENT) do |comment|
          body = Regexp.last_match(1).to_s.lines
          kept = body.reject do |line|
            match = DIRECTIVE.match(line)
            next line.strip.empty? unless match

            name, value = match[2].to_s, match[3].to_s.delete(%q("'))
            value = value[/\Aurl\((.*)\)\z/, 1] if name == "backgroundImage"
            next false unless value && (name != "class" || (value.split - CLASSES).empty?) && (name != "backgroundImage" || match[1] == "_")
            if name == "backgroundColor" && !Parser::PageSettings::COLOR.match?(value)
              state.delete(name) if match[1] == ""
              next false
            end
            next false if name == "paginate" && value == "false" && state["footer"]

            local[name] = value
            state[name] = value if match[1] == ""
            true
          end
          next comment if kept == body

          kept.empty? ? "" : "<!--#{kept.join}-->\n"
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
