# frozen_string_literal: true

require "commonmarker"
require "rouge"
require_relative "../fragment"
require_relative "page_settings"
require_relative "inline_spans"
require_relative "code_attributes"

module Suada
  class Parser
    class BlockClassifier
      BLOCKS = { paragraph: Fragment::Paragraph, list: Fragment::List, block_quote: Fragment::Blockquote,
                 table: Fragment::Table }.freeze
      NO_HIGHLIGHTER = { syntax_highlighter: nil }.freeze
      RAW_HELP = "rewrite the content using Markdown headings, paragraphs, lists, quotes, tables or code blocks"

      def initialize(source, options)
        @source = source
        @path = source.path
        @options = options
      end

      def classify(node, offset)
        line = node.source_position[:start_line] + offset
        return comment(node.literal, line) if node.type == :html_block

        spans = InlineSpans.new(node, @path, offset)
        children = node.to_a
        if node.type == :paragraph && children.size == 1 && children.first.type == :image
          image = children.first
          validate_tree(image, offset, single_image: true)
          return Fragment::Image.new(line, plain_text(image), image.url)
        end
        validate_tree(node, offset)
        case node.type
        when :heading
          inline = children.map { |child| child.to_html(options: @options, plugins: NO_HIGHLIGHTER) }.join
          Fragment::Heading.new(line, node.header_level, spans.html(inline), spans.text(plain_text(node)))
        when :code_block
          language, attrs = node.fenced? ? CodeAttributes.parse(@source.lines.fetch(line - 1), @path, line) : [nil, {}]
          if language && !Rouge::Lexer.find(language)
            error(line, "unknown code language '#{language}'", "use a Rouge language name or omit it")
          end
          Fragment::Code.new(line, language, node.string_content, attrs)
        else
          klass = BLOCKS[node.type]
          error(line, "unsupported Markdown construct '#{node.type}'", RAW_HELP) unless klass
          html = if %i[list block_quote].include?(node.type) && node.walk.any? { |child| child.type == :code_block }
                   node.to_html(options: @options)
                 else
                   node.to_html(options: @options, plugins: NO_HIGHLIGHTER)
                 end
          klass.new(line, spans.html(html))
        end
      end

      private

      def validate_tree(node, offset, single_image: false)
        node.walk do |child|
          line = child.source_position[:start_line] + offset
          case child.type
          when :html_block, :html_inline
            hint = child.literal.to_s.start_with?("<!--") ? "put each comment on its own line" : RAW_HELP
            error(line, "raw HTML is not allowed", hint, code: "SU0210")
          when :image
            error(line, "an image must occupy its own paragraph", "place the image in a separate paragraph") unless single_image
          when :footnote_reference, :footnote_definition
            error(line, "footnotes are not supported", "write the footnote as regular slide content")
          end
        end
      end

      def plain_text(node)
        node.walk.filter_map { |part| part.string_content if %i[text code].include?(part.type) }.join
      end

      def comment(raw, line)
        match = /\A\s*<!--(.*?)-->\s*\z/m.match(raw)
        unless match && !match[1].include?("-->")
          error(line, "raw HTML is not allowed", RAW_HELP, code: "SU0210")
        end
        body = match[1]
        text = body.strip
        return PageSettings.parse(text, @path, line) if text.start_with?("{")

        Note.new(body.freeze, line)
      end

      def error(line, message, help, **diagnostic)
        raise BuildError.new(kind: :parse, file: @path, line:, message:, help:, **diagnostic)
      end
    end
  end
end
