# frozen_string_literal: true

require "commonmarker"
require_relative "../fragment"
require_relative "../language"
require_relative "../mermaid"
require_relative "page_settings"
require_relative "inline_spans"
require_relative "code_attributes"

module Suada
  class Parser
    class BlockClassifier
      BLOCKS = { paragraph: Fragment::Paragraph, list: Fragment::List, block_quote: Fragment::Blockquote,
                 alert: Fragment::Blockquote, table: Fragment::Table, description_list: Fragment::Definitions }.freeze
      NO_HIGHLIGHTER = { syntax_highlighter: nil }.freeze
      MEDIA_OPTIONS = { play: :flag, captions: :string, lang: :string, poster: :string }.freeze
      RAW_HELP = "rewrite the content using Markdown headings, paragraphs, lists, quotes, tables or code blocks; " \
                 "only <br>, <kbd>, <sub>, <sup>, <ruby> and <rt> are allowed, without attributes"
      TAG_HELP = {
        "img" => "write ![Description](image.png), with a size such as {width=50%} after it",
        "div" => 'for columns, write <!-- {"layout":"columns"} --> and put the content in ::: {slot=left} and ::: {slot=right}',
        "p center" => 'remove the tag; to center the slide, write <!-- {"layout":"center"} -->',
        "span u font" => "write [text]{mark=a} to highlight text",
        "rp" => "remove the tag and its bracket; Suada adds brackets where only the text remains",
        "b strong" => "write **text**", "i em" => "write *text*", "s del strike" => "write ~~text~~", "code" => "write `text`",
        "h1 h2 h3 h4 h5 h6" => "write one # for each level and a space before the heading", "blockquote" => "write > before each line",
        "ul ol li" => "write - or 1. before each item", "input" => "write - [ ] or - [x] before a task", "pre" => "write ``` on the lines before and after the code",
        "table thead tbody tr th td" => "write a Markdown table, or put the values in a csv code block",
        "svg" => "save the drawing as a file and write ![Description](drawing.svg)", "toc" => "for a table of contents, write ::: {use=agenda}",
        "style" => "put the rules in css/local.css next to the deck, and set a theme such as theme: light to keep the other styles",
        "a" => "write [text](https://example.com)", "iframe" => "slides cannot embed a web page; write a link such as [Demo](https://example.com)",
        "video" => "write ![Description](demo.mp4)", "audio" => "write ![Description](talk.mp3)",
        "v-click" => "write +++ {carry} on its own line to show what follows in a new step",
        "v-clicks" => 'write <!-- {"reveal":true} --> to show list items one at a time'
      }.flat_map { |tags, help| tags.split.map { |tag| [tag, help] } }.to_h.freeze
      # The default titles in a Japanese deck.
      ALERTS = { "Note" => "補足", "Tip" => "ヒント", "Important" => "重要", "Warning" => "警告", "Caution" => "注意" }.freeze
      ALERT_TITLE = %r{(?<=<p class="markdown-alert-title">)(?:#{ALERTS.keys.join('|')})(?=</p>)}
      # Commonmarker 2 marks a formula.
      NESTED_CODE = %r{<pre lang="([^"]*)"(?: data-math-style="display")?><code>(.*?)</code></pre>}m

      def initialize(source, options, plugins, lang)
        @plugins = plugins
        @japanese = lang.match?(/\Aja(-|\z)/i)
        @source = source
        @path = source.path
        @options = options
      end

      def classify(node, offset)
        line = node.source_position[:start_line] + offset
        return comment(node.literal, line) if node.type == :html_block

        children = node.to_a
        if node.type == :paragraph && (images = standalone(children, line))
          return images.map { |image, link, attrs, position| embed(image, link, attrs, position, offset) }
        end
        spans = InlineSpans.new(node, @path, offset)
        validate_tree(node, offset)
        case node.type
        when :heading
          inline = children.map { |child| child.to_html(options: @options, plugins: NO_HIGHLIGHTER) }.join
          Fragment::Heading.new(line, node.header_level, spans.html(inline), spans.text(plain_text(node)))
        when :code_block
          attrs = {} #: settings
          opening = @source.lines.fetch(line - 1)
          if node.fenced? && opening.lstrip.start_with?("$$") then language = "math"
          elsif node.fenced? then language, attrs = CodeAttributes.parse(opening, @path, line, @plugins.hooks.fetch(:fence).keys)
          end
          if attrs[:src] && !node.string_content.empty?
            error(line, "source excerpt fences must be empty", "remove the code between the fences or remove src and range/region", code: "SU0220")
          end
          if language && @plugins.hooks.fetch(:fence).key?(language)
            input = Plugins::Input.new(node.string_content, attrs, line)
            return @plugins.run(:fence, language, input, line)
          end
          return BLOCKS.fetch(:paragraph).new(line, "<p>#{MathML.new(node.string_content, @path, line + 1).render('block')}</p>") if language == "math"
          if language && DataTable::SEPARATORS.key?(language) && !attrs[:src]
            html = DataTable.html(node.string_content, language, attrs[:columns]) { |index, message, help| error(index ? line + 1 + index : line, message, help) }
            return Fragment::Table.new(line, html)
          end
          return diagram(node.string_content, attrs, line) if language == "mermaid"

          if language && !DataTable::SEPARATORS.key?(language) && !Language.find(language)
            error(line, "code language '#{language}' needs its plugin", "add plugins: #{language} to the frontmatter") if Plugins::OFFICIAL.include?(language)
            names = [*DataTable::SEPARATORS.keys, "math", *Language.names]
            error(line, "unknown code language '#{language}'", Hint.near(language, names, "use a Rouge language name or omit it"))
          end
          Fragment::Code.new(line, language, node.string_content, attrs)
        else
          if node.type == :paragraph && @source.lines.fetch(line - 1).strip == "$$" && node.none? { |child| child.type == :math }
            error(line, "display math is cut off by other Markdown", "use a ```math fence, or put $$ on the lines before and after the formula")
          end
          klass = BLOCKS[node.type]
          error(line, "unsupported Markdown construct '#{node.type}'", RAW_HELP) unless klass
          lines = [] #: Array[Integer]
          node.walk { |child| lines << (offset + child.source_position[:start_line] + 1) if child.type == :code_block && child.fence_info[/\A\S+/] == "math" }
          html = highlight(node.to_html(options: @options, plugins: NO_HIGHLIGHTER), lines)
          html = html.gsub(ALERT_TITLE, ALERTS) if @japanese
          klass.new(line, spans.html(html))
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

      # Without the plugin, the built-in components draw what they can.
      def diagram(code, attrs, line)
        fault = nil #: String?
        text = Mermaid.convert(code) { |statement| fault ||= statement[/\S.*/] }
        unless text
          row = code.lines.index { |item| item.include?(fault) } if fault
          error(line + (row ? row + 1 : 0), fault ? "unsupported '#{fault[0, 40]}' in a Mermaid diagram" : "unsupported Mermaid diagram",
                "use a flowchart or state diagram with differently named boxes that arrows connect, a sequence diagram, a mind map or a pie chart, or add plugins: mermaid to the frontmatter")
        end
        name, variant, body, rest = text.match(/\A::: \{use=(\w+)(?: variant=(\w+))?\}\n(.*?)^:::(.*)\z/m).to_a.drop(1)
        blocks = lambda do |markdown|
          Parser.markdown(markdown, @options).map do |node|
            offset = line - node.source_position[:start_line]
            validate_tree(node, offset)
            BLOCKS.fetch(node.type).new(line, InlineSpans.new(node, @path, offset).html(node.to_html(options: @options, plugins: NO_HIGHLIGHTER)))
          end
        end #: ^(String) -> Array[Fragment::block]
        [Fragment::Component.new(line:, name: name.to_s, key: attrs[:k], children: blocks.call(body.to_s), active: attrs[:active], variant:), *blocks.call(rest.to_s)]
      end

      # Code inside a list or quote gets the same classes as a code block of its own. A formula starts on the next of the lines.
      def highlight(html, lines)
        html.gsub(NESTED_CODE) do |block|
          language, code = Regexp.last_match&.captures || raise
          next "<p>#{MathML.new(CGI.unescapeHTML(code.to_s), @path, lines.shift || raise).render('block')}</p>" if language == "math"

          lexer = Language.find(CGI.unescapeHTML(language.to_s))
          next block unless lexer

          tokens = Rouge::Formatters::HTML.new.format(lexer.lex(CGI.unescapeHTML(code.to_s)))
          %(<pre><code class="language-#{language} highlight">#{tokens}</code></pre>)
        end
      end

      # A paragraph that holds only images, linked or not, puts each of them in the image slot.
      def standalone(children, line)
        found = [] #: Array[[Commonmarker::Node, Commonmarker::Node?, String?, Integer]]
        previous = nil #: Commonmarker::Node?
        children.each do |child|
          image = child.type == :link && child.one? ? child.first : child
          if image && image.type == :image
            found << [image, (child if child.type == :link), nil, line]
          elsif child.type == :text && %i[image link].include?(previous&.type) && (match = /\A\{(.*)\}\s*\z/.match(child.string_content))
            found.fetch(-1)[2] = match[1]
          elsif %i[softbreak linebreak].include?(child.type) then line += 1
          elsif child.type != :text || !child.string_content.strip.empty? then return nil
          end
          previous = child
        end
        found unless found.empty?
      end

      def embed(image, link, attributes, line, offset)
        InlineSpans.new(image, @path, offset)
        validate_tree(image, offset)
        src = image.url
        element = Fragment::Media.element(src)
        alt = plain_text(image)
        unless element
          attrs = attributes ? InlineSpans.image_attributes(attributes, @path, line) : {} #: settings
          # Commonmarker escapes the address and empties an unsafe one.
          attrs = attrs.merge(href: link.to_html(options: @options)[/<a href="([^"]*)"/, 1]) if link
          attrs = attrs.merge(caption: image.title) unless image.title.strip.empty?
          return Fragment::Image.new(line, alt, src, attrs)
        end

        error(line, "video and audio cannot be links", "remove the link around the file") if link
        attrs = attributes ? Attributes.parse(attributes, allowed: MEDIA_OPTIONS, file: @path, line:) : {} #: settings
        if attrs[:lang] && (!attrs[:captions] || !/\A[a-zA-Z]{2,8}(?:-[a-zA-Z0-9]{1,8})*\z/.match?(attrs[:lang]))
          error(line, "invalid caption language", "use captions=demo.vtt lang=ja")
        end
        attrs = attrs.merge(caption: image.title) unless image.title.strip.empty?
        Fragment::Media.new(line, alt, src, element, attrs.fetch(:play, false), attrs.except(:play))
      end

      def validate_tree(node, offset)
        node.walk do |child|
          line = child.source_position[:start_line] + offset
          case child.type
          when :html_block, :html_inline
            next if child.type == :html_inline && InlineSpans::TAG.match?(child.literal)

            raw_html(child.literal.to_s, line)
          end
        end
      end

      def plain_text(node)
        node.walk.filter_map do |part|
          case part.type
          when :math then part.literal
          when :text, :code then part.string_content
          when :shortcode then part.to_html
          when :html_inline
            case part.literal
            when /\A<br/i then " "
            when /\A<rt/i then "（"
            when %r{\A</rt}i then "）"
            end
          end
        end.join
      end

      def comment(raw, line)
        match = /\A\s*<!--(.*?)-->\s*\z/m.match(raw)
        raw_html(raw, line) unless match && !match[1].include?("-->")
        body = match[1]
        text = body.strip
        return PageSettings.parse(text, @path, line, @plugins.transitions) if text.start_with?("{")

        Note.new(body.freeze, line)
      end

      def raw_html(source, line)
        error(line, "the comment is not closed", "end the comment with -->", code: "SU0210") if source.match?(/\A\s*<!--(?!.*-->)/m)
        tag, name = source.match(%r{\A\s*(</?([a-z][a-z0-9-]*))}i)&.captures
        help = source.start_with?("<!--") ? "put each comment on its own line" : TAG_HELP.fetch(name.to_s.downcase, RAW_HELP)
        error(line, "raw HTML is not allowed#{": #{tag}>" if tag}", help, code: "SU0210")
      end

      def error(line, message, help, **diagnostic)
        raise BuildError.new(kind: :parse, file: @path, line:, message:, help:, **diagnostic)
      end
    end
  end
end
