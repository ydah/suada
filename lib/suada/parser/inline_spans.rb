# frozen_string_literal: true

require "cgi/escape"
require_relative "../attributes"
require_relative "math_ml"
require_relative "../fragment"

module Suada
  class Parser
    class InlineSpans
      OPEN = "\u{F0001}"
      MID = "\u{F0002}"
      CLOSE = "\u{F0003}"
      RESERVED = /[\u{F0001}-\u{F0003}]/
      TAG = %r{\A<(?:br\s*/?|(?<close>/)?(?<name>kbd|sub|sup|ruby|rt))>\z}i
      # Browsers hide the brackets. They keep a reading apart from its word where only the text remains.
      READING = { "<rt>" => "<rp>（</rp><rt>", "</rt>" => "</rt><rp>）</rp>" }.freeze
      OMITTED = "<!-- raw HTML omitted -->"
      MARKERS = /#{OPEN}(\d+)#{MID}|#{CLOSE}/
      OPTIONS = { k: :key, from: :key, in: %w[fade rise draw none], out: %w[fade sink none], morph: %w[text],
                  delay: 0..5000, mark: :key, wipe: :flag }.freeze
      BODY = /\{((?:[^{}"']|"(?:\\.|[^"\\])*"|'[^']*')*)\}/

      # Korean separates words with spaces, so Hangul is not here.
      WIDE = /[\p{Han}\u3000-\u30FF\u31F0-\u31FF\uFF01-\uFF9F]/
      INLINE = "(?:strong|em|del|mark|a|span|code|sub|sup|kbd|ruby|rt|rp)"
      WRAPPED = %r{<pre.*?</pre>|(?<=#{WIDE})(?<close>(?:</#{INLINE}>)*)\n(?<open>(?:<#{INLINE}\b[^>]*>)*)(?=#{WIDE})}m

      IMAGE_OPTIONS = { width: :string, height: :string, fit: %w[contain cover fill none scale-down] }.freeze
      SIZE = /\A(?:0|(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)(?:%|px))\z/

      # Chrome and Safari show a line break as a space, which Chinese and Japanese text does not use.
      def self.join_wide_lines(html)
        return html unless WIDE.match?(html)

        html.gsub(WRAPPED) { |found| found.start_with?("<pre") ? found : "#{Regexp.last_match(:close)}#{Regexp.last_match(:open)}" }
      end

      def self.image_attributes(body, file, line)
        attrs = Attributes.parse(body, allowed: IMAGE_OPTIONS, file:, line:)
        attrs.slice(:width, :height).each do |name, size|
          next if SIZE.match?(size)

          raise BuildError.new(kind: :parse, file:, line:, message: "invalid image #{name} '#{size}'", help: "use a percentage or a length in pixels, such as #{name}=40% or #{name}=300px")
        end
        attrs
      end

      def initialize(node, file, offset)
        @file = file
        @offset = offset
        @tags = []
        @math = {}
        @html = [] #: Array[String]
        @images = [] #: Array[Fragment::Image]
        node.walk do |child|
          @html << (child.literal.match?(/\A<br/i) ? "<br>\n" : child.literal.downcase.gsub(%r{</?rt>}, READING)) if child.type == :html_inline
          if child.type == :math
            tag = child.to_html
            display = tag.start_with?('<span data-math-style="display">') ? "block" : "inline"
            @math[tag] = MathML.new(child.literal, @file, @offset + child.source_position[:start_line]).render(display)
          end
          if reserved?(child)
            error(@offset + child.source_position[:start_line], "reserved motion marker in source", "remove the private-use character")
          end
        end
        mark(node) unless node.type == :image
      end

      def html(value)
        value = value.gsub(/<span data-math-style="(?:inline|display)">[^<]*<\/span>/, @math) unless @math.empty?
        # Commonmarker leaves a comment in place of each tag, in source order.
        images = @images.each
        value = value.gsub(/<img [^>]*>/) do
          image = images.next
          image.tag(image.src, %( class="suada-inline" data-suada-line="#{image.line}"))
        end
        tags = @html.each
        value = value.gsub(OMITTED) { tags.next } unless @html.empty?
        value = value.gsub(MARKERS) { |marker| marker == CLOSE ? "</span>" : @tags.fetch(Regexp.last_match(1).to_i) }
        InlineSpans.join_wide_lines(value)
      end

      def text(value)
        value.gsub(MARKERS, "")
      end

      private

      def reserved?(node)
        case node.type
        when :text, :code then RESERVED.match?(node.string_content)
        when :image, :link then RESERVED.match?(node.url) || RESERVED.match?(node.title)
        end
      end

      def mark(parent)
        stack = [] #: Array[[String, Integer, Integer]]
        buffers = [] #: Array[[Commonmarker::Node, String]]
        last_type = nil
        open = [] #: Array[[String, Integer]]
        parent.each do |child|
          if child.type == :text
            input = child.string_content
            line = @offset + child.source_position[:start_line]
            if %i[link image].include?(last_type) && input.match?(/\A\{\s*[a-z][a-z0-9-]*(?:[=\s}])/)
              error(line, "attributes after a link", "wrap the entire link: [[label](url)]{k=name}") if last_type == :link

              body = /\A#{BODY}/.match(input) || error(line, "expected a closing brace for image attributes", "complete the attributes")
              input = body.post_match
              @images[-1] = @images.fetch(-1).with(attrs: InlineSpans.image_attributes(body[1].to_s, @file, line))
            end
            buffers << [child, scan(input, stack, line)]
          elsif child.type == :html_inline
            tag = TAG.match(child.literal)
            next unless tag && (name = tag[:name]&.downcase)

            line = @offset + child.source_position[:start_line]
            unless tag[:close]
              error(line, "<rt> outside <ruby>", "write <ruby>漢字<rt>かんじ</rt></ruby>") if name == "rt" && open.last&.first != "ruby"
              next open << [name, line]
            end

            unmatched("/#{name}", line) unless open.pop&.first == name
          elsif child.type == :image
            line = @offset + child.source_position[:start_line]
            error(line, "video and audio must occupy their own paragraph", "place the file in a separate paragraph") if Fragment::Media.element(child.url)
            alt = child.walk.filter_map { |part| part.type == :shortcode ? part.to_html : (part.string_content if %i[text code].include?(part.type)) }.join
            @images << Fragment::Image.new(line, alt, child.url, {})
          elsif !%i[code html_inline escaped].include?(child.type)
            mark(child)
          end
          last_type = child.type
        end
        unclosed = open.last
        unmatched(unclosed[0], unclosed[1]) if unclosed
        buffers.each { |node, buffer| node.string_content = buffer unless node.string_content == buffer }
      end

      def unmatched(name, line)
        error(line, "unmatched HTML tag <#{name}>", "open and close the tag within the same text, emphasis, link or table cell")
      end

      def scan(input, stack, line)
        scanner = StringScanner.new(input)
        out = +""
        until scanner.eos?
          if scanner.scan(/\[/)
            stack << [out, out.length, line]
            out << "["
          elsif scanner.check(/\]\{/)
            scanner.getch
            unless scanner.scan(BODY)
              error(line, "expected a closing brace for inline attributes", "complete the attributes or escape the closing bracket")
            end
            body = scanner[1] || raise
            error(line, "no opening bracket at this nesting level", "keep both brackets within the same emphasis or link") unless (opening = stack.pop)
            opener, index, opening_line = opening
            opener[index, 1] = "#{OPEN}#{@tags.size}#{MID}"
            @tags << open_tag(body, line, opening_line)
            out << CLOSE
          elsif scanner.scan(/\]/)
            stack.pop
            out << "]"
          else
            out << (scanner.scan(/[^\[\]]+/) || raise)
          end
        end
        out
      end

      def open_tag(body, line, opening_line)
        attrs = Attributes.parse(body, allowed: OPTIONS, file: @file, line:)
        if attrs[:morph] && !attrs[:k]
          error(line, "morph=text needs a key", "give this span the same key in both steps")
        end
        if attrs.delete(:wipe)
          unless attrs[:mark]
            raise BuildError.new(kind: :motion, file: @file, line:, message: "wipe needs a mark on this span",
                                 help: "add a mark tone or remove wipe")
          end
          attrs[:"mark-in"] = "wipe"
        end
        values = attrs.merge(:"suada-line" => opening_line)
        "<span" + values.map { |name, value| %( data-#{name}="#{CGI.escapeHTML(value.to_s)}") }.join + ">"
      end

      def error(line, message, help)
        raise BuildError.new(kind: :parse, file: @file, line:, message:, help:)
      end
    end
  end
end
