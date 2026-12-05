# frozen_string_literal: true

require "cgi/escape"
require_relative "../attributes"
require_relative "math_ml"

module Suada
  class Parser
    class InlineSpans
      OPEN = "\u{F0001}"
      MID = "\u{F0002}"
      CLOSE = "\u{F0003}"
      RESERVED = /[\u{F0001}-\u{F0003}]/
      MARKERS = /#{OPEN}(\d+)#{MID}|#{CLOSE}/
      OPTIONS = { k: :key, from: :key, in: %w[fade rise draw none], out: %w[fade sink none], morph: %w[text],
                  delay: 0..5000, mark: :key, wipe: :flag }.freeze
      BODY = /\{((?:[^{}"']|"(?:\\.|[^"\\])*"|'[^']*')*)\}/

      def initialize(node, file, offset)
        @file = file
        @offset = offset
        @tags = []
        @math = {}
        node.walk do |child|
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
        value.gsub(MARKERS) { |marker| marker == CLOSE ? "</span>" : @tags.fetch(Regexp.last_match(1).to_i) }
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
        parent.each do |child|
          if child.type == :text
            input = child.string_content
            line = @offset + child.source_position[:start_line]
            if %i[link image].include?(last_type) && input.match?(/\A\{\s*[a-z][a-z0-9-]*(?:[=\s}])/)
              error(line, "attributes after a link or image", "wrap the entire link: [[label](url)]{k=name}")
            end
            buffers << [child, scan(input, stack, line)]
          elsif !%i[code html_inline escaped image].include?(child.type)
            mark(child)
          end
          last_type = child.type
        end
        buffers.each { |node, buffer| node.string_content = buffer unless node.string_content == buffer }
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
