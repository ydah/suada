# frozen_string_literal: true

require "strscan"
require_relative "../../mermaid"

module Suada
  module Migration
    module Slidev
      # The Markdown of one slide without HTML tags, as the text of each step.
      class Content
        TAG = %r{<(?<close>/)?(?<name>[A-Za-z][\w.-]*(?::[\w-]+)*)(?=[\s/>])(?<attributes>(?:"[^"]*"|'[^']*'|[^'">])*?)(?<void>/)?>}
        FENCE = /^[ \t]*(?<ticks>`{3,})[^\n]*\n(?:.*?\n)??[ \t]*\k<ticks>`*[ \t]*$/m
        TOKEN = /#{FENCE}|<!--.*?-->|<(?<raw>style|script)\b.*?<\/\k<raw>\s*>|^<<<[ \t]+[^\n]+|^\$\$[ \t]*\{[^}\n]*\}|(?<code>(?<!`)`+)(?!`)(?:(?!\n[ \t]*\n).)*?(?<!`)\k<code>(?!`)|#{TAG}/m
        NOTE = /<!--((?:(?!-->).)*)-->\s*((?:<(style|script)\b.*?<\/\3\s*>\s*)*)\z/m
        PLAIN = %w[div span p section article header footer main center small font u ins button figure figcaption transform autofittext v-drag v-click v-after v-clicks].freeze
        WRAPPED = { "b" => "**", "strong" => "**", "i" => "*", "em" => "*", "code" => "`", "mark" => "==", "s" => "~~", "del" => "~~", "strike" => "~~" }.freeze
        KEPT = %w[kbd sub sup ruby rt].freeze
        BLOCK = %w[div p section article header footer main center figure ul ol v-click v-after v-clicks].freeze
        # Icons can also have names such as MdiGithub.
        ICON = /\A<(?:(?!v-)\w+[-:]|(?:AntDesign|Bi|Bx|Carbon|Ci[bl]|Codicon|Devicon|Fa\d?|FileIcons|Fluent|Heroicons|Ic|Ion|Logos|Lucide|Mdi|Noto|Octicon|Ph|Ri|SimpleIcons|SkillIcons|Tabler|Twemoji|Ui[lm]|VscodeIcons)[A-Z])/
        # A tag inside a list item, quote or table row must not end it.
        INSIDE = /^[ \t]*(?:[-*+>|]|\d+\.)[^\n]*\z/
        TEMPLATE = %r{<template\s+#(\d+)(?:(-)(\d+)?)?\s*>(.*?)</template\s*>}m
        FOCUS = /^([ \t]*`{3,}[^\n]*?[{ ]focus=)([^\s}]+)/
        # The default widths of a slide in Suada and in Slidev.
        SCALE = 1280.0 / 980
        Part = Data.define(:text, :from, :until, :list)
        Open = Struct.new(:name, :start, :from, :indent, :clicks, :href)

        attr_reader :note

        # Slidev ignores the lines after the end of the code.
        def self.within(range, count)
          range.split(",").filter_map do |part|
            first, last = part.split("-", 2).map(&:to_i)
            next if first.to_i > count

            last.to_i > count || last == 0 ? "#{first}-#{count}" : part
          end.join(",")
        end

        # Steps that differ only in the lines of code that they show are one step in Suada.
        def self.together(steps)
          steps.chunk_while { |a, b| a.gsub(FOCUS, '\1') == b.gsub(FOCUS, '\1') }.map do |texts|
            ranges = texts.map { |text| text.to_enum(:gsub, FOCUS).map { Regexp.last_match(2).to_s } }.transpose
            texts.fetch(0).gsub(FOCUS) do
              all = ranges.shift.to_a
              "#{Regexp.last_match(1)}#{all.uniq.size == 1 ? all.first : all.join('|')}"
            end
          end
        end

        def initialize(body, dir, base)
          @dir = dir
          @base = base
          note = NOTE.match(body)
          body = "#{note.pre_match}#{note[2]}" if note
          text = note ? note[1].to_s.gsub(/\[click(?::\w+)?\][ \t]*/, "").strip : ""
          @note = text.empty? ? "" : "<!--\n#{text}\n-->"
          @parts = [] #: Array[Part]
          @open = [] #: Array[Open]
          @text = +""
          @count = 0
          @from = 0
          @last = 0
          @indent = 0
          @moves = 0
          read(body)
        end

        # All clicks belong to one list, or to lists without another list around them.
        def reveal?
          clicks, still = @parts.partition { |part| part.from.positive? }
          !clicks.empty? && clicks.all?(&:list) && clicks.map(&:from).then { |from| from == from.uniq.sort } && @parts.none?(&:until) && nodes(still.map(&:text).join).none? { |node| node.type == :list }
        end

        def steps
          @steps ||= begin
            total = [@count, @last].max
            changes = [0, *@parts.flat_map { |part| [part.from, part.until] }.compact].uniq.sort
            last = reveal? ? [total] : changes.select { |step| step <= total }
            texts = last.map { |step| tidy(@parts.select { |part| part.from <= step && (part.until.nil? || step < part.until) }.map(&:text).join) }
            texts = texts.chunk_while { |a, b| a == b }.map(&:first)
            texts.shift while texts.size > 1 && texts.first.to_s.empty?
            Content.together(texts)
          end
        end

        # Slidev serves public/ at the root of the site.
        def resolve(path)
          # YAML reads a path that starts with a colon as a symbol.
          path = path.to_s
          return path if path.match?(%r{\A(?:[a-z][a-z\d+.-]*:|//|#)}i)
          return path.delete_prefix("@/") if path.start_with?("@/")
          return Pathname(File.join(@base, path)).cleanpath.to_s.delete_prefix("/") unless path.start_with?("/")

          name = path.delete_prefix("/")
          File.file?(File.join(@dir, name)) && !File.file?(File.join(@dir, "public", name)) ? name : "public/#{name}"
        end

        private

        def nodes(text) = Commonmarker.parse(text.encode("UTF-8"), options: { extension: Parser::EXTENSIONS }).to_a

        def tidy(text) = text.gsub(/#{FENCE}|[ \t]+$|\n{3,}/m) { |found| found.include?("```") ? found : found[/\n+/] ? "\n\n" : "" }.strip.encode("UTF-8")

        def read(body)
          scanner = StringScanner.new(body, fixed_anchor: true)
          until scanner.eos?
            start = scanner.pos
            unless scanner.scan_until(TOKEN)
              prose(scanner.rest)
              break
            end
            token = scanner.matched.to_s
            prose(body.byteslice(start...(scanner.pos - token.bytesize)).to_s)
            if token.start_with?("<!--") then comment(token, scanner)
            elsif scanner[:raw] then next
            elsif scanner[:ticks] then fence(token)
            elsif token.start_with?("<<<") then import(token)
            elsif token.start_with?("$$") then math(token)
            elsif scanner[:code] then @text << token
            else tag(scanner, token)
            end
          end
          flush
        end

        def comment(_token, _scanner) = nil

        def math(_token) = @text << "$$"

        def scale = SCALE

        def prose(text)
          text = text.gsub(/(?<=\n)[ \t]+/) { |space| space[@indent..].to_s }
          text = text.sub(/\A[ \t]+/) { |space| space[@indent..].to_s } if @text.empty? || @text.end_with?("\n")
          text = text.gsub(/(!\[[^\]\n]*\]\()([^()\s]+)/) { "#{Regexp.last_match(1)}#{resolve(Regexp.last_match(2).to_s)}" }
          @text << text.gsub(/(?<=[\])*`])\{[.#:][^}\n]*\}|^\{[.#:][^}\n]*\}$/, "")
        end

        def flush(list: false)
          unless @text.empty?
            # Text that Slidev never shows gets one step, so that it is not lost.
            finish = [@until, @from + 1].max if @until
            @last = [@last, finish].max if finish && finish != @until
            @parts << Part.new(@text, @from, finish, list)
          end
          @text = +""
          # The rest of each open tag starts here.
          @open.each { |entry| entry.start = 0 }
        end

        def tag(scanner, token)
          name = scanner[:name].to_s.downcase
          return close(name, token) if scanner[:close]

          attributes = scanner[:attributes].to_s.scan(/([:@\w.-]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"']+)))?/).to_h { |key, *values| [key.to_s.downcase, values.compact.first.to_s] }
          attributes["src"] ||= attributes[":src"].to_s[/\A'([^']*)'\z/, 1].to_s
          block = @text.empty? || @text.match?(/\n[ \t]*\z/)
          clicks = block && (name == "v-clicks" || attributes.key?("v-clicks"))
          click = %w[v-click v-after].include?(name) ? name : attributes.keys.find { |key| key.match?(/\Av-(?:click|after)(?:\.|\z)/) } unless clicks || !block
          from = [@from, @until] if click || clicks #: [Integer, Integer?]?
          flush if from
          moment(click, attributes) if click
          if void(name, attributes, token, scanner, !scanner[:void].nil?)
            finish(from) if from
            return
          end

          entry = Open.new(name, @text.size, from, @indent, clicks ? (attributes["at"] || attributes[":at"]).to_s : nil, attributes["href"])
          # The first line inside a tag tells how far its content is indented.
          @indent = scanner[1].to_s.size if scanner.check(/[ \t]*\n(?:[ \t]*\n)*([ \t]*)(?=\S)/)
          @open << entry
        end

        # Sets when the content of a tag appears and disappears. A sign counts from the click before.
        def moment(key, attributes)
          value = key.start_with?("v-after") ? "+0" : (attributes[key] || attributes["at"] || attributes[":at"]).to_s
          return if value == "false"

          first, last = value.delete("[]'\" ").split(",")
          start = click(first, @count)
          finish = click(last, start) if last
          @count = start unless first.to_s.match?(/\A\d/)
          @count += finish - start if finish && last.to_s.start_with?("+")
          hide = key.include?(".hide") || attributes.key?("hide")
          # Slidev takes 0 as 1.
          start = [start, 1].max if last.nil? && first.to_s.match?(/\A\d/)
          @last = [@last, start, finish].compact.max
          if hide then @until = [start, @until].compact.min
          else
            @from = [start, @from].max
            @until = [finish, @until].compact.min
          end
        end

        def click(text, before) = text.to_s.match?(/\A\d+\z/) ? text.to_i : before + (text.to_s[/\A[+-]\d+\z/] || 1).to_i

        # Handles tags that have no content, and returns nil for all others.
        def void(name, attributes, token, scanner, single)
          closing = %r{\s*</#{Regexp.escape(name)}\s*>}i
          empty = single || scanner.check(closing)
          if name == "br"
            line = @text.match?(/(?:\A|\n)[ \t>]*\z/)
            @text << "<br>" unless line || scanner.check(/[ \t]*\n[ \t]*\n|\s*\z/)
          elsif %w[img video source].include?(name) && !attributes["src"].to_s.empty?
            media(name, attributes)
            scanner.scan_until(%r{</video\s*>}i) if name == "video" && !single
          elsif (name == "video" && scanner.check(/\s*<source\b/)) || (%w[v-switch vswitch].include?(name) && !attributes.key?("at") && switch(scanner))
            return true
          elsif name == "youtube" && attributes["id"] then @text << "[YouTube](https://www.youtube.com/watch?v=#{attributes['id']})"
          elsif name == "iframe" && attributes["src"].to_s.match?(%r{\Ahttps?://}) then @text << "[#{attributes['title'].to_s.empty? ? attributes['src'] : attributes['title'].to_s.delete('[]')}](#{attributes['src']})"
          elsif name == "rp" then scanner.skip(%r{[^<\n]*</rp\s*>}i)
          elsif %w[poweredbyslidev hr arrow v-drag-arrow vdragarrow].include?(name) then nil
          elsif name == "toc"
            first, last = %w[mindepth maxdepth].map { |side| (attributes[side] || attributes[":#{side}"]).to_i }
            @text << "\n\n<Toc #{first} #{last}>\n\n"
          elsif name == "qrcode" && (link = attributes.values_at("data", "value", "href", "url", "text").compact.first) && !link.strip.empty? && !INSIDE.match?(@text)
            @text << "\n\n```qr\n#{link.strip}\n```\n\n"
          elsif name == "tweet" && attributes["id"] then @text << "[Tweet](https://x.com/i/status/#{attributes['id']})"
          elsif name == "table" && (rows = table(scanner))
            @text << "\n\n#{rows}\n\n"
            return true
          elsif empty && ICON.match?(token)
            # The space next to an icon would keep ** from starting or ending bold text.
            scanner.scan(closing) unless single
            space = scanner.scan(/[ \t]+/) if @text.match?(/(?:\A|[\s*_~(\[])\z/)
            @text.sub!(/([*_~(\[][^\n]*\S)[ \t]+\z/, '\1') if !space && scanner.check(/[*_~)\]]/)
            return true
          elsif PLAIN.include?(name) || WRAPPED.key?(name) || KEPT.include?(name) || name.match?(/\A(?:h[1-6]|li|ul|ol|a)\z/)
            return single ? true : nil
          else
            @text << token
            return true
          end
          scanner.scan(closing) unless single
          true
        end

        # Shows each template from its click until the next one starts or its own range ends. Returns nil for other content.
        def switch(scanner)
          html = scanner.check_until(%r{</v-?switch\s*>}i).to_s
          inner = html.sub(%r{</v-?switch\s*>\z}i, "")
          return if INSIDE.match?(@text) || html.empty? || !inner.gsub(TEMPLATE, "").strip.empty? || inner.scan(/<template\b/).size != inner.scan(TEMPLATE).size

          templates = inner.scan(TEMPLATE).map { |first, dash, last, body| [first.to_s.to_i, dash, last, body.to_s] } #: Array[[Integer, String?, String?, String]]
          return if templates.empty?

          flush
          size = 0
          templates = templates.sort_by { |first, _| first }
          templates.each_with_index do |(first, dash, last, body), index|
            finish = last ? last.to_i : templates.dig(index + 1, 0)
            finish ||= first + 1 unless dash
            size = [size, finish ? finish - 1 : first].max
            text = Content.new(body, @dir, @base).steps.last.to_s
            @parts << Part.new("\n\n#{text}\n\n", @count + first, finish && (@count + finish), false)
          end
          @count += size
          scanner.pos += html.bytesize
          true
        end

        # Moves past a table that Markdown can show, and returns its rows. Returns nil for all others.
        def table(scanner)
          html = scanner.check_until(%r{</table\s*>}i).to_s
          return if INSIDE.match?(@text) || html.empty? || html.match?(/<table\b|\b(?:col|row)span\b|\bv-|\{\{|```/i)

          cells = html.scan(%r{<tr\b[^>]*>(.*?)</tr\s*>}mi).map { |(row)| row.to_s.scan(%r{<(t[hd])\b[^>]*>(.*?)</\1\s*>}mi) }.reject(&:empty?)
          width = cells.map(&:size).max.to_i
          return if width.zero? || cells.sum(&:size) != html.scan(/<t[hd]\b/i).size

          # Markdown needs a heading row, and shows nothing for an empty one.
          cells = [[["th", ""]], *cells] unless cells[0].all? { |kind, _| kind.to_s.casecmp?("th") }
          rows = [cells[0] + ([["th", ""]] * (width - cells[0].size)), *cells.drop(1)].map do |row|
            row.map { |_, cell| Content.new(cell.to_s, @dir, @base).steps.last.to_s.gsub(/\s*\n[ \t]*\n\s*/, "<br>").gsub(/(?<!\\)\|/, "\\|") }
          end
          return if rows.flatten.any? { |cell| cell.match?(/^[ \t]*(?:[-*+#>]|\d+\.)[ \t]|<br>(?:[-*+#>]|\d+\.)[ \t]/) }

          scanner.pos += html.bytesize
          lines = rows.map { |row| "| #{row.map { |cell| cell.split.join(' ') }.join(' | ')} |" }
          lines.insert(1, "|#{' --- |' * width}").join("\n")
        end

        def media(name, attributes)
          size = %w[width height].filter_map do |side|
            number, unit = attributes[side].to_s.match(/\A(\d+(?:\.\d+)?)(px|%)?\z/)&.captures
            "#{side}=#{unit == '%' ? "#{number}%" : "#{(number.to_f * scale).round}px"}" if number
          end
          label = attributes["alt"].to_s.delete("[]\n")
          label = "Video" if name != "img" && label.empty?
          @text << "![#{label}](#{resolve(attributes['src'].to_s)})#{"{#{size.join(' ')}}" if name == 'img' && !size.empty?}"
        end

        def close(name, token)
          return if name == "video"

          index = @open.rindex { |entry| entry.name == name }
          return (@text << token unless PLAIN.include?(name) || name == "a") unless index

          entry = @open.delete_at(index)
          @indent = entry.indent
          if entry.from
            if entry.clicks then items(entry.clicks)
            elsif !PLAIN.include?(name) then @text = wrap(name, @text, entry.href)
            end
            return finish(entry.from) unless name == "li"

            # An empty line between the items would spread out the list.
            @text = @text.delete_prefix("\n").chomp
            flush
            @from, @until = entry.from
          elsif entry.start <= @text.size
            content = @text.slice!(entry.start..).to_s
            @text << wrap(name, content, entry.href)
          end
        end

        def finish(from)
          @text << "\n\n" unless @text.empty?
          flush
          @from, @until = from
        end

        def wrap(name, content, href)
          line = content.split.join(" ")
          if PLAIN.include?(name) || %w[ul ol].include?(name)
            content = content.gsub(/\n[ \t]*\n(?=[ \t]*- )/, "\n") if %w[ul ol].include?(name)
            return content if line.empty? || !BLOCK.include?(name) || INSIDE.match?(@text)

            return "\n\n#{content}\n\n"
          end
          return "" if line.empty?
          return "[#{line}](#{href})" if name == "a" && href
          return "<#{name}>#{line}</#{name}>" if KEPT.include?(name)
          return "#{WRAPPED[name]}#{line}#{WRAPPED[name]}" if WRAPPED.key?(name)
          return "\n\n#{'#' * name[1].to_i} #{line}\n\n" if name.start_with?("h")
          return content unless name == "li"

          depth = @open.count { |entry| %w[ul ol].include?(entry.name) }
          "#{"\n" unless @text.end_with?("\n")}#{'  ' * [depth - 1, 0].max}- #{content.strip}\n"
        end

        def items(at)
          before = @count
          at = at.delete("'\" ")
          @count = click(at, before) - 1
          text = @text
          @text = +""
          lines = text.lines
          found = nodes(text)
          list = !found.empty? && found.all? { |node| node.type == :list }
          starts = found.flat_map { |node| node.type == :list ? node.to_a : [node] }.map { |node| node.source_position[:start_line] - 1 }
          # The lines of a flowchart appear together.
          inside = false
          within = lines.map { |line| line.start_with?(":::") ? (inside = !inside) && false : inside }
          starts = starts.reject { |start| within[start] || lines[start] == ":::\n" || lines[start] == ":::" }
          [*starts, lines.size].each_cons(2) do |first, last|
            @from = (@count += 1)
            text = lines[first.to_i...last].to_a.join
            ranges = text[FOCUS, 2].to_s.split("|")
            if ranges.size > 1
              frames(ranges, @count + 1) { |range| text.sub(FOCUS) { "#{Regexp.last_match(1)}#{range}" } }
              @count += ranges.size - 1
            else
              @text << text
              flush(list:)
            end
          end
          @last = [@last, @count].max
          @count = before if at.match?(/\A\d+\z/)
        end

        def fence(token)
          token = token.gsub(/^[ \t]+/) { |space| space[@indent..].to_s }
          info = token.lines.first.to_s
          return move(token) if info.include?("magic-move")

          @text << "\n" unless ["\n", nil].include?(@text[-1])
          chart = Mermaid.convert(token.lines[1..-2].to_a.join) if info.match?(/\A`+[ \t]*mermaid\b/)
          return @text << chart if chart

          walk(info, token.lines.size - 2) { |range| "#{options(info, range)}\n#{token.lines.drop(1).join}" }
        end

        # Each range of lines after the first takes a click.
        def walk(info, count = nil)
          ranges = focus(info, count)
          return @text << yield(ranges.first) if ranges.size < 2
          # The items of v-clicks get their clicks later.
          return @text << yield((ranges - ["hide"]).join("|")) if @open.any?(&:clicks)

          flush
          quoted, at = info.match(/\bat:\s*(['"]?)([+-]?\d+)/)&.captures
          at = at.to_s.delete("+") if quoted == ""
          start = click(at, @count)
          start = [start, 1].max if at.to_s.match?(/\A\d/)
          @count = start + ranges.size - 2 unless at.to_s.match?(/\A\d/)
          frames(ranges, start) { |range| yield(range) }
        end

        def frames(ranges, start)
          @last = [@last, start + ranges.size - 2].max
          finish = [@until, @from + 1].max if @until
          ranges.each_with_index do |range, index|
            from = index.zero? ? @from : [@from, start + index - 1].max
            to = index == ranges.size - 1 ? finish : [start + index, finish].compact.min
            @parts << Part.new(yield(range), from, to, false) unless range == "hide" || (to && to <= from)
          end
        end

        def options(info, range = nil)
          open, language, rest = info.match(/\A([ \t]*`{3,})[ \t]*([\w+#.-]*)(.*)/)&.captures
          attributes = [] #: Array[String]
          title = rest.to_s[/\[([^\]]+)\]/, 1]
          attributes << %(title="#{title.delete('"')}") if title
          attributes << "focus=#{range}" if range
          attributes << "lines" if rest.to_s.match?(/\blines:\s*true/)
          attributes.clear if %w[mermaid plantuml].include?(language)
          "#{open}#{language}#{" {#{attributes.join(' ')}}" unless attributes.empty?}"
        end

        def focus(text, count = nil)
          ranges = text[/\{((?:\d[\d,\s-]*|\*|all|none|hide)?(?:\|(?:\d[\d,\s-]*|\*|all|none|hide)?)*)\}/, 1].to_s.split("|", -1).map { |range| range.delete(" ") }
          ranges = ranges.map { |range| range == "hide" ? range : Content.within(range, count) } if count
          ranges = ranges.map { |range| range == "hide" || range.match?(/[1-9]/) ? range : "all" }
          ranges.any? { |range| range != "all" } && ranges != ["hide"] ? ranges : []
        end

        # Each code block of a magic move replaces the one before it, and Suada animates code with the same key.
        def move(token)
          flush
          key = (@moves += 1) == 1 ? "code" : "code-#{@moves}"
          blocks = token.lines[1..-2].to_a.join.scan(/^[ \t]*(`{3,})([^\n]*)\n(.*?)^[ \t]*\1[ \t]*$/m)
          blocks.each_with_index do |(ticks, info, code), index|
            from = index.zero? ? @from : (@count += 1)
            line = options("#{ticks}#{info}").sub(/\s*\{(.*)\}\z/, "")
            title = info.to_s[/\[([^\]]+)\]/, 1]
            text = "\n#{line} {k=#{key}#{%( title="#{title.delete('"')}") if title}}\n#{code}#{ticks}\n"
            @parts << Part.new(text, from, index == blocks.size - 1 ? nil : @count + 1, false)
          end
        end

        def import(token)
          path, rest = token.delete_prefix("<<<").strip.split(/\s+/, 2)
          file, region = path.to_s.split("#", 2)
          source = resolve(file.to_s)
          attributes = ["src=#{source}", region ? "region=#{region}" : "range=all"]
          full = File.join(@dir, source)
          walk(rest.to_s, (File.foreach(full).count if !region && File.file?(full))) { |range| "```#{File.extname(file.to_s).delete_prefix('.')} {#{[*attributes, *("focus=#{range}" if range)].join(' ')}}\n```" }
        end
      end
    end
  end
end
