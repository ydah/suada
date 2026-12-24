# frozen_string_literal: true

require "commonmarker"
require_relative "../fragment"
require_relative "page_settings"
require_relative "inline_spans"
require_relative "code_attributes"

module Suada
  class Parser
    class BlockClassifier
      BLOCKS = { paragraph: Fragment::Paragraph, list: Fragment::List, block_quote: Fragment::Blockquote,
                 alert: Fragment::Blockquote, table: Fragment::Table }.freeze
      NO_HIGHLIGHTER = { syntax_highlighter: nil }.freeze
      IMAGE_OPTIONS = { width: :string, height: :string, fit: %w[contain cover fill none scale-down] }.freeze
      MEDIA_OPTIONS = { play: :flag, captions: :string, lang: :string, poster: :string }.freeze
      SIZE = /\A(?:0|(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)(?:%|px))\z/
      RAW_HELP = "rewrite the content using Markdown headings, paragraphs, lists, quotes, tables or code blocks; " \
                 "only <br>, <kbd>, <sub> and <sup> are allowed, without attributes"
      NESTED_CODE = %r{<pre lang="([^"]*)"><code>(.*?)</code></pre>}m

      def initialize(source, options, plugins)
        @plugins = plugins
        @source = source
        @path = source.path
        @options = options
      end

      def classify(node, offset)
        line = node.source_position[:start_line] + offset
        return comment(node.literal, line) if node.type == :html_block

        children = node.to_a
        if node.type == :paragraph && children.first&.type == :image
          suffix = children[1]
          attrs = /\A\{(.*)\}\z/.match(suffix.string_content) if children.size == 2 && suffix&.type == :text
          return embed(children.fetch(0), attrs&.[](1), line, offset) if children.one? || attrs
        end
        spans = InlineSpans.new(node, @path, offset)
        validate_tree(node, offset)
        case node.type
        when :heading
          inline = children.map { |child| child.to_html(options: @options, plugins: NO_HIGHLIGHTER) }.join
          Fragment::Heading.new(line, node.header_level, spans.html(inline), spans.text(plain_text(node)))
        when :code_block
          attrs = {} #: settings
          language, attrs = CodeAttributes.parse(@source.lines.fetch(line - 1), @path, line, @plugins.hooks.fetch(:fence).keys) if node.fenced?
          if attrs[:src] && !node.string_content.empty?
            error(line, "source excerpt fences must be empty", "remove the code between the fences or remove src and range/region", code: "SU0220")
          end
          if language && @plugins.hooks.fetch(:fence).key?(language)
            input = Plugins::Input.new(node.string_content, attrs, line)
            return @plugins.run(:fence, language, input, line)
          end
          return BLOCKS.fetch(:paragraph).new(line, "<p>#{MathML.new(node.string_content, @path, line + 1).render('block')}</p>") if language == "math"
          if language && !Rouge::Lexer.find(language)
            if Plugins::OFFICIAL.include?(language)
              error(line, "code language '#{language}' needs its plugin", "add plugins: #{language} to the frontmatter")
            end
            names = Rouge::Lexer.all.flat_map { |lexer| [lexer.tag, *lexer.aliases] }
            error(line, "unknown code language '#{language}'", Hint.near(language, names, "use a Rouge language name or omit it"))
          end
          Fragment::Code.new(line, language, node.string_content, attrs)
        else
          if node.type == :paragraph && @source.lines.fetch(line - 1).strip == "$$" && node.none? { |child| child.type == :math }
            error(line, "display math is cut off by other Markdown", "use a ```math fence, or remove blank lines and any + or - that starts a line")
          end
          klass = BLOCKS[node.type]
          error(line, "unsupported Markdown construct '#{node.type}'", RAW_HELP) unless klass
          klass.new(line, spans.html(highlight(node.to_html(options: @options, plugins: NO_HIGHLIGHTER))))
        end
      end

      def footnote(node, offset)
        validate_tree(node, offset)
        spans = InlineSpans.new(node, @path, offset)
        item = Nokogiri::HTML5.fragment(node.to_html(options: @options, plugins: NO_HIGHLIGHTER)).at_css("li") || raise
        content = node.map { |child| child.to_html(options: @options, plugins: NO_HIGHLIGHTER) }.join
        [item["id"] || raise, [offset + node.source_position[:start_line], spans.html(content)]]
      end

      private

      # Code inside a list or quote gets the same classes as a code block of its own.
      def highlight(html)
        html.gsub(NESTED_CODE) do |block|
          language, code = Regexp.last_match&.captures || raise
          lexer = Rouge::Lexer.find(CGI.unescapeHTML(language.to_s))
          next block unless lexer

          tokens = Rouge::Formatters::HTML.new.format(lexer.lex(CGI.unescapeHTML(code.to_s)))
          %(<pre><code class="language-#{language} highlight">#{tokens}</code></pre>)
        end
      end

      def embed(image, attributes, line, offset)
        InlineSpans.new(image, @path, offset)
        validate_tree(image, offset, single_image: true)
        src = image.url
        element = Fragment::Media.element(src)
        options = element ? MEDIA_OPTIONS : IMAGE_OPTIONS
        attrs = attributes ? Attributes.parse(attributes, allowed: options, file: @path, line:) : {} #: settings
        alt = plain_text(image)
        if element
          if attrs[:lang] && (!attrs[:captions] || !/\A[a-zA-Z]{2,8}(?:-[a-zA-Z0-9]{1,8})*\z/.match?(attrs[:lang]))
            error(line, "invalid caption language", "use captions=demo.vtt lang=ja")
          end
          return Fragment::Media.new(line, alt, src, element, attrs.fetch(:play, false), attrs.except(:play))
        end

        attrs.slice(:width, :height).each do |name, size|
          error(line, "invalid image #{name} '#{size}'", "use a percentage or a length in pixels") unless SIZE.match?(size)
        end
        Fragment::Image.new(line, alt, src, attrs)
      end

      def validate_tree(node, offset, single_image: false)
        node.walk do |child|
          line = child.source_position[:start_line] + offset
          case child.type
          when :html_block, :html_inline
            next if child.type == :html_inline && InlineSpans::TAG.match?(child.literal)

            hint = child.literal.to_s.start_with?("<!--") ? "put each comment on its own line" : RAW_HELP
            error(line, "raw HTML is not allowed", hint, code: "SU0210")
          when :image
            error(line, "an image must occupy its own paragraph", "place the image in a separate paragraph") unless single_image
          end
        end
      end

      def plain_text(node)
        node.walk.filter_map do |part|
          case part.type
          when :math then part.literal
          when :text, :code then part.string_content
          when :html_inline then " " if part.literal.match?(/\A<br/i)
          end
        end.join
      end

      def comment(raw, line)
        match = /\A\s*<!--(.*?)-->\s*\z/m.match(raw)
        unless match && !match[1].include?("-->")
          error(line, "raw HTML is not allowed", RAW_HELP, code: "SU0210")
        end
        body = match[1]
        text = body.strip
        return PageSettings.parse(text, @path, line, @plugins.transitions) if text.start_with?("{")

        Note.new(body.freeze, line)
      end

      def error(line, message, help, **diagnostic)
        raise BuildError.new(kind: :parse, file: @path, line:, message:, help:, **diagnostic)
      end
    end
  end
end
