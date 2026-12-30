# frozen_string_literal: true

module Suada
  class LSP
    class Document
      LIMIT = 8 * 1024 * 1024
      attr_reader :path, :uri, :text, :lines, :version

      def initialize(uri, text, version = nil)
        raise ArgumentError, "invalid document" unless uri.is_a?(String) && text.is_a?(String) && (version.nil? || version.is_a?(Integer))
        parsed = URI.parse(uri)
        raise ArgumentError, "expected a local file URI" unless parsed.scheme == "file" && [nil, "", "localhost"].include?(parsed.host)
        @path = URI::RFC2396_PARSER.unescape(parsed.path.to_s)
        raise ArgumentError, "expected an absolute path" unless @path.start_with?("/") && !@path.include?("\0")
        @path = @path.delete_prefix("/") if Gem.win_platform? && %r{\A/[A-Za-z]:/}.match?(@path)
        @uri = uri
        replace(text)
        @version = version
      end

      def replace(text)
        raise ArgumentError, "document too large" if text.bytesize > LIMIT
        raise ArgumentError, "invalid UTF-8" unless text.valid_encoding?
        @text = text.gsub(/\r\n?/, "\n")
        @lines = @text.split("\n", -1)
        @lines = [""] if @lines.empty?
        offset = 0
        @starts = @lines.map { |line| start = offset; offset += line.size + 1; start }
        @tokens = nil
      end

      def change(changes, version)
        prior_version = @version
        raise ArgumentError, "invalid change" unless changes.is_a?(Array) && version.is_a?(Integer)
        return false if prior_version && version <= prior_version
        previous = text
        changes.each do |change|
          raise ArgumentError, "invalid edit" unless change.is_a?(Hash) && change["text"].is_a?(String)
          insertion = change.fetch("text")
          if (range = change["range"])
            raise ArgumentError, "invalid range" unless range.is_a?(Hash)
            start = offset(range.fetch("start"))
            finish = offset(range.fetch("end"))
            raise ArgumentError, "reversed range" if finish < start
            insertion = @text[0...start].to_s + insertion + @text[finish..].to_s
          end
          replace(insertion)
        end
        @version = version
        true
      rescue ArgumentError, KeyError, TypeError
        replace(previous) if previous
        raise
      end

      def offset(position)
        raise ArgumentError, "invalid position" unless position.is_a?(Hash)
        line = position.fetch("line")
        column = position.fetch("character")
        raise ArgumentError, "invalid position" unless line.is_a?(Integer) && column.is_a?(Integer) && line >= 0 && column >= 0
        raise ArgumentError, "invalid line" if line >= @lines.size
        value = @lines.fetch(line)
        encoded = value.encode("UTF-16LE").byteslice(0, [column, value.bytesize].min * 2) || raise
        raise ArgumentError, "invalid UTF-16 position" unless encoded.valid_encoding?
        @starts.fetch(line) + encoded.encode("UTF-8").length
      end

      def position(offset)
        line = (@starts.bsearch_index { |start| start > offset } || @starts.length) - 1
        { line:, character: @lines.fetch(line)[0, offset - @starts.fetch(line)].to_s.encode("UTF-16LE").bytesize / 2 }
      end

      def range(start, finish)
        { start: position(start), end: position(finish) }
      end

      def line_range(first, last = first)
        first = first.clamp(0, @lines.size - 1)
        last = last.clamp(first, @lines.size - 1)
        range(@starts.fetch(first), @starts.fetch(last) + @lines.fetch(last).size)
      end

      def span_range(span)
        line = ((span[:line] || 1) - 1).clamp(0, @lines.size - 1)
        last = ((span[:end_line] || (line + 1)) - 1).clamp(line, @lines.size - 1)
        left = ((span[:column] || 1) - 1).clamp(0, @lines.fetch(line).size)
        right = ((span[:end_column] || (@lines.fetch(last).size + 1)) - 1).clamp(0, @lines.fetch(last).size)
        range(@starts.fetch(line) + left, @starts.fetch(last) + right)
      end

      # Turns the hint in a diagnostic into an edit when the misspelled name occurs once on the reported line.
      def correction(diagnostic)
        rewritten(diagnostic) || renamed(diagnostic)
      end

      # Offers an edit of the reported line when the help leaves only one way to correct it.
      def rewritten(diagnostic)
        line = diagnostic.span.line
        text = @lines.fetch(line - 1, "").chomp if line
        return unless line && text

        help = diagnostic.help
        text = affected(help, @lines.drop(line - 1).map(&:chomp), text)
        shown = diagnostic.message[/the audience can see '(.+)'\z/m, 1].to_s
        form = help[/\A(?:write|put the value in quotes:) (.+)\z/, 1].to_s
        sign = help[/ between (\$+) and /, 1]
        changed = case help
                  when /\Aleave a blank line above ---/ then "\n---" if text == "---"
                  when /\Aput a normal space after the #/ then text.sub(/\A(#+)\u3000*(?=[^\s#])/, '\1 ')
                  when /\Awrite # with a normal space/ then text.sub(/\A[#＃]+[ \u3000]*/) { |signs| "#{'#' * signs.count('#＃')} " }
                  when /\Astart each line with/ then text.split("\n").map { |item| listed(item) }.join("\n")
                  when /\Aput the formula between/ then text.sub(Lint::LATEX) { |formula| sign == "$" ? "$#{formula[2..-3].to_s.strip}$" : "$$#{formula[2..-3]}$$" }
                  when /\Awrite !\[\]\(/ then text.sub(shown) { form }
                  when /\Aremove the spaces just inside/ then text.sub(shown) { "**#{shown[2..-3].to_s.gsub(/\A[ \u3000]+|[ \u3000]+\z/, '')}**" }
                  when /\Aremove the space between \]/ then text.sub(shown) { shown.sub("] (", "](") }
                  when /\Awrite %20 for each space/ then text.sub(shown) { shown.sub(/\]\(.*/m) { |target| target.gsub(" ", "%20") } }
                  when /\Aput the value in quotes: / then form
                  when /\Awrite ::: \{use=[\w-]+\}\z/ then form if text.start_with?(":::")
                  when /\Awrite <!-- \{.*\} -->\z/ then text.sub(/<!--.*-->/) { form }
                  when /\Awrite [\w+#.-]+ \{diff.*\}\z/ then text.sub(/(?<=`|~)\s*diff\s.*/) { form }
                  end
        return if changed.nil? || changed == text

        more = text.count("\n")
        span = diagnostic.span.with(column: 1, end_line: line + more, end_column: text[/[^\n]*\z/].to_s.size + 1)
        title = if changed.start_with?("\n") then "Add a blank line above ---"
                else more.zero? ? "Change to '#{changed.strip}'" : "Change #{more + 1} lines"
                end
        diagnostic.with(span:, fixes: [{ title:, edits: [{ span: span.to_h, text: changed }] }])
      end

      def listed(line)
        space, number = line.match(Lint::BULLET)&.captures
        "#{space.to_s.gsub("\u3000", '  ')}#{number ? "#{number.tr('０-９', '0-9')}." : '-'} #{line.sub(Lint::BULLET, '')}"
      end

      # A list or a formula can take more lines than the reported one.
      def affected(help, lines, text)
        if help.start_with?("start each line with") then lines.take_while { |line| line.match?(Lint::BULLET) }.join("\n")
        elsif help.start_with?("put the formula between $$") && (size = lines.index { |line| line.include?("\\]") }) then lines.first(size + 1).join("\n")
        else text
        end
      end

      def renamed(diagnostic)
        name = diagnostic.help[/\Adid you mean '(.+?)'\?/, 1]
        typo = diagnostic.message[/\Ainvalid value for '.+?': (.+)\z/, 1] || diagnostic.message[/'(.+?)'/, 1] || diagnostic.message[%r{#([^/]+)}, 1]
        line = diagnostic.span.line
        return unless name && typo && line

        text = @lines.fetch(line - 1, "")
        columns = text.enum_for(:scan, /(?<![\w-])#{Regexp.escape(typo)}(?![\w-])/).map { Regexp.last_match&.begin(0).to_i + 1 }
        return unless columns.one?

        span = diagnostic.span.with(column: columns.first, end_line: line, end_column: columns.sum + typo.size)
        diagnostic.with(span:, fixes: [{ title: "Change to '#{name}'", edits: [{ span: span.to_h, text: name }] }])
      end

      def css? = File.extname(path).downcase == ".css"
      def tokens = @tokens ||= Keys.new(text, css?, config: File.basename(path) == "suada.yml").tokens

      def token_at(point)
        at = offset(point)
        tokens.find { |token| token.start <= at && at < token.finish }
      end
    end
  end
end
