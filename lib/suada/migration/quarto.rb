# frozen_string_literal: true

require "json"
require "strscan"
require_relative "marp"
require_relative "slidev"
require_relative "marp/html"

module Suada
  module Migration
    # Rewrites a Quarto presentation in the revealjs format. Suada runs no code, so the output of code cells is left out.
    module Quarto
      FENCE = Slidev::Content::FENCE
      TILDES = /^(?<space>[ \t]*)(?<tildes>~{3,})(?<info>[^\n]*\n)(?<lines>(?:.*?\n)??)[ \t]*\k<tildes>~*[ \t]*$/m
      LINE = /#{FENCE}\n?|[^\n]*\n|[^\n]+\z/
      DIV = /\A\s*:{3,}\s*(?:\{((?:"[^"]*"|'[^']*'|[^}"'])*)\}|([\w-]+))\s*:*\s*\z/
      CLOSE = /\A\s*:{3,}\s*\z/
      # Braces right after a link or a span belong to it, and others can be text.
      BRACES = /(?<![\])])\{(\s*(?:[#.][\w:.-]|[\w-]+\s*=)[^{}\n]*|-)\}/
      HEADING = /\A(\#{1,6})(?:[ \t]+(.*?))?[ \t]*#{BRACES}?[ \t]*\n?\z/
      RULE = /\A(?:-[ \t]*){3,}\n?\z|\A(?:\*[ \t]*){3,}\n?\z|\A(?:_[ \t]*){3,}\n?\z/
      PAUSE = /^\. \. \.[ \t]*(?:\n|\z)/
      INCLUDE = /^[ \t]*\{\{<\s*include\s+["']?([^\s"'>]+)["']?\s*>\}\}[ \t]*$/
      CHILD = /\A[ \t]*`{3,}[ \t]*\{r\b[^\n]*?(?:\bchild\s*=\s*|\}[ \t]*\n(?:\#\|[^\n]*\n)*?\#\|[ \t]*child:[ \t]*)["']([^"'\n]+)["']/
      INLINE = /(?<code>`+)(?!`).*?(?<!`)\k<code>(?!`)|(?<math>(?<!\\)\$\$(?m:.*?)\$\$|(?<![\\$])\$(?=[^\s$])[^$\n]*(?<=\S)\$(?!\d))|\{\{<\s*(?<short>[\w-]+)(?<value>[^{}]*)>\}\}|(?<![~\\\/])~(?<sub>[^\s~\/][^\s~]*)~(?!~)|(?<!\\)\^(?<sup>[^\s^\[\]]+)\^|(?<image>!)?\[(?<text>(?:[^\[\]\n]|\[[^\[\]\n]*\])*)\](?:\((?<src>[^()\s]+)(?<title>\s+"[^"\n]*")?\s*\))?(?<braces>\{[^{}\n]*\})?/
      ATTRIBUTE = /#([\w:.-]+)|\.([\w-]+)|([\w-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'}]+))/
      CELL = /\A(\{?)\{([A-Za-z][\w-]*)([^}]*)\}/
      # A cell that runs, without the options that hide what it shows.
      OUTPUT = /^[ \t]*`{3,}[ \t]*\{(?!mermaid\b)[A-Za-z][\w-]*(?![^\n]*\b(?:include|eval)\s*=\s*F)(?![^\n]*\n(?:\s*(?:\#|\/\/)\|[^\n]*\n)*?\s*(?:\#|\/\/)\|\s*(?:(?:include|eval):\s*false|child:))/
      RESULT = /`r [^`\n]+`/
      ALERTS = %w[note tip important warning caution].freeze
      DARK = %w[dark black night moon league blood dracula].freeze
      PIXELS = { "" => 1, "px" => 1, "in" => 96, "cm" => 37.8, "mm" => 3.78, "pt" => 1.33 }.freeze
      Block = Data.define(:kind, :text, :attributes, :children, :from, :until)
      # An image or a span with this class in a paragraph of its own.
      FRAGMENT = /(?:\A|(?<=\A\n)|(?<=\n\n))(!?\[[^\]\n]*\](?:\([^()\n]*\))?\{[^{}\n]*\.fragment\b[^{}\n]*\}[ \t]*)(?=\n[ \t]*\n|\n?\z)/
      Slide = Data.define(:level, :title, :attributes, :blocks)

      def self.convert(source)
        head, text = split_head(source.text)
        # An extension has a format name such as clean-revealjs.
        formats = head["format"].is_a?(Hash) ? head["format"] : {} #: Hash[String, untyped]
        options = head.merge(formats.find { |name, value| name.to_s.end_with?("revealjs") && value.is_a?(Hash) }&.last || {})
        text = insert(text, source.dir, source.path).gsub(/#{FENCE}|(?<!`)`[^`\n]+`(?!`)|<!--.*?-->[ \t]*\n?/m) { |found| found.start_with?("<!--") ? "" : found }
        keys = [] #: Array[String]
        slides = [nil, *split(parse(text), (options["slide-level"] || 2).to_i)].each_cons(2).filter_map do |previous, slide|
          slide(slide, options, keys, morph: [previous, slide].all? { |item| item && item.attributes["auto-animate"] == "true" }) if slide
        end
        "---\n#{settings(options).join}---\n\n#{[opening(options), *slides].compact.join("\n---\n\n")}"
      end

      def self.split_head(text)
        match = /\A(?:\s*\n)?---[ \t]*\n(.*?)^(?:---|\.\.\.)[ \t]*(?:\n|\z)/m.match(text.delete_prefix("\uFEFF"))
        found = Slidev.mapping(match[1].to_s) if match
        match && found ? [found, match.post_match] : [{}, text]
      end
      private_class_method :split_head

      def self.insert(text, dir, path, seen = [])
        text = text.gsub(/#{FENCE}|#{TILDES}/) do |found|
          match = Regexp.last_match || raise
          next found unless match[:tildes]

          mark = "`" * [3, *match[:lines].to_s.scan(/`+/).map { |run| run.size + 1 }].max.to_i
          "#{match[:space]}#{mark}#{match[:info]}#{match[:lines]}#{match[:space]}#{mark}"
        end
        text.gsub(/#{FENCE}|#{INCLUDE}/) do |found|
          name = found.match?(/\A[ \t]*`/) ? found[CHILD, 1] : found[INCLUDE, 1]
          next found unless name

          file = Pathname(name.delete_prefix("/")).cleanpath.to_s
          full = File.join(dir, file)
          unless !file.start_with?("..") && File.file?(full) && !seen.include?(file)
            raise BuildError.new(kind: :asset, message: "cannot include '#{name}'", file: path, help: "put the file inside the deck directory, or remove its include line")
          end

          insert(split_head(Source.read(full).text).last, dir, path, [*seen, file])
        end
      end
      private_class_method :insert

      def self.attributes(text)
        found = { "classes" => [] } #: Hash[String, untyped]
        text.to_s.scan(ATTRIBUTE) do |id, name, key, *values|
          if id then found["id"] = id
          elsif name then found["classes"] += [name]
          else found[key.to_s] = values.compact.first.to_s
          end
        end
        found
      end

      def self.parse(text)
        root = [] #: Array[Block]
        open = [[nil, root]] #: Array[[Hash[String, untyped]?, Array[Block]]]
        close = lambda do
          attributes, children = open.pop || raise
          open.fetch(-1)[1] << Block.new(:div, "", attributes || {}, children, 0, nil)
        end
        text.gsub(LINE).to_a.each do |token|
          blocks = open.fetch(-1)[1]
          if token.match?(/\A[ \t]*`{3,}[^\n]*\n/) && token.match?(FENCE) then blocks << Block.new(:code, token.chomp, {}, [], 0, nil)
          elsif (match = DIV.match(token)) then open << [match[1] ? attributes(match[1]) : { "classes" => [match[2].to_s] }, []]
          elsif CLOSE.match?(token) then close.call if open.size > 1
          elsif blocks.last&.kind == :text then blocks[-1] = blocks.fetch(-1).with(text: blocks.fetch(-1).text + token)
          else blocks << Block.new(:text, token, {}, [], 0, nil)
          end
        end
        close.call while open.size > 1
        root
      end
      private_class_method :parse

      def self.split(blocks, level)
        slides = [Slide.new(0, nil, { "classes" => [] }, [])]
        blocks.each do |block|
          next slides.last&.blocks&.push(block) unless block.kind == :text

          rest = +""
          keep = lambda do
            slides.last&.blocks&.push(block.with(text: rest)) unless rest.strip.empty?
            rest = +""
          end
          block.text.each_line do |line|
            # A line of dashes right below text makes that text a heading.
            next rest << line unless rest.strip.empty? || rest.match?(/\n[ \t]*\n\z/) || line.start_with?("#")

            heading = HEADING.match(line)
            if heading && heading[1].to_s.size <= level
              keep.call
              slides << Slide.new(heading[1].to_s.size, heading[2].to_s, attributes(heading[3]), [])
            elsif RULE.match?(line)
              keep.call
              slides << Slide.new(0, nil, { "classes" => [] }, [])
            else
              rest << line
            end
          end
          keep.call
        end
        slides.reject { |slide| slide.title.to_s.empty? && slide.blocks.empty? && slide.attributes.size == 1 }
      end
      private_class_method :split

      def self.settings(options)
        theme = [options["theme"]].flatten.compact.map(&:to_s)
        rows = { title: plain(options["title"]), author: names(options["author"]).join(", "), lang: options["lang"].to_s,
                 theme: theme.intersect?(DARK) ? "dark" : "light", footer: plain(options["footer"]) }
        rows = rows.merge(logo: options["logo"]) if options["logo"].is_a?(String)
        rows = rows.merge(page_numbers: "true") if options["slide-number"] && options["slide-number"] != "false"
        rows = rows.merge(progress: "true") unless options["progress"].to_s == "false"
        rows = rows.merge(aspect_ratio: "4:3") if options["width"].to_i.positive? && options["width"].to_i * 3 == options["height"].to_i * 4
        rows = rows.merge(transition: "fade") if options["transition"] == "fade"
        rows.reject { |_, value| value.to_s.empty? }.map { |name, value| "#{name}: #{value.to_s.match?(%r{\A[\w./-]+\z}) ? value : JSON.generate(value)}\n" }
      end
      private_class_method :settings

      def self.names(authors)
        list = authors.is_a?(Array) ? authors : [authors]
        list.filter_map { |author| author.is_a?(Hash) ? author["name"] : author }.map { |name| plain(name.is_a?(Hash) ? name.values.join(" ") : name) }.reject(&:empty?)
      end
      private_class_method :names

      def self.plain(text)
        Marp.unescape(prose(text.to_s, {}).gsub(/!?\[([^\]\n]*)\]\([^()\n]*\)/, '\1').gsub(%r{</?[A-Za-z][^>\n]*>}, " ").gsub(/\*\*|__|[*`]/, "")).split.join(" ")
      end
      private_class_method :plain

      # Quarto makes the first slide from the metadata.
      def self.opening(options)
        title = plain(options["title"])
        return if title.empty?

        found = options["title-slide-attributes"].is_a?(Hash) ? options["title-slide-attributes"].transform_keys { |name| name.to_s.delete_prefix("data-") } : {} #: Hash[String, untyped]
        date = options["date"].to_s
        lines = [plain(options["subtitle"]), names(options["author"]).join(", "), (date unless date.match?(/\A(?:today|now|last-modified|Sys\..*)?\z/))].reject { |line| line.to_s.empty? }
        "<!-- #{JSON.generate({ layout: 'center' }.merge(background(found)))} -->\n# #{title}\n#{lines.map { |line| "\n#{line}\n" }.join}"
      end
      private_class_method :opening

      def self.background(attributes)
        color = (attributes["background-color"] || attributes["data-background"]).to_s
        value = attributes["background-image"].to_s.sub(%r{\A/(?!/)}, "")
        value = Colors.hex(color).to_s if value.empty?
        value.empty? ? {} : { background: value }
      end
      private_class_method :background

      # Gives a paragraph that appears on its own the shape of a div.
      def self.fragments(blocks)
        blocks.flat_map do |block|
          next [block.with(children: fragments(block.children))] unless block.kind == :text

          block.text.split(FRAGMENT).map.with_index do |text, index|
            part = block.with(text:)
            index.odd? ? Block.new(:div, "", attributes(text[/\{([^{}]*)\}[ \t]*\z/, 1]), [part], 0, nil) : part
          end
        end
      end
      private_class_method :fragments

      def self.places(blocks) = blocks.flat_map { |block| [block.attributes["fragment-index"].to_s[/\A\d+\z/]&.to_i, *places(block.children)] }.compact
      private_class_method :places

      def self.slide(slide, options, keys, morph:)
        parts = fragments(slide.blocks)
        # The fragments with a number come first, and those with the same number appear together.
        order = places(parts).uniq.sort
        count = order.size
        base = 0
        mark = lambda do |blocks|
          blocks.flat_map do |block|
            case block.kind
            when :text
              block.text.split(PAUSE, -1).map.with_index do |text, index|
                base = (count += 1) if index.positive?
                block.with(text:, from: base)
              end
            when :div
              next [] if notes?(block)
              names = block.attributes["classes"]
              next block.with(from: base, children: mark.call(block.children)) unless names.include?("fragment")

              around = base
              place = order.index(block.attributes["fragment-index"].to_s.to_i) if block.attributes["fragment-index"]
              step = place ? place + 1 : (count += 1)
              if names.include?("fade-out")
                children = mark.call(block.children)
                next block.with(from: around, until: [step, latest(children, around) + 1].max, children:)
              end

              base = [base, step].max
              finish = step + 1 if names.intersect?(%w[fade-in-then-out current-visible])
              from = base
              children = mark.call(block.children)
              base = around
              block.with(from:, until: finish && [finish, latest(children, from) + 1].max, children:)
            else
              text = code(block.text, options)
              first, *rest = text[Slidev::Content::FOCUS, 2].to_s.split("|")
              next block.with(from: base) if rest.empty?

              # Each range of lines after the first takes a step.
              places = [base, *rest.map { count += 1 }]
              [first, *rest].zip(places, places.drop(1)).map do |range, from, finish|
                Block.new(:ready, text.sub(Slidev::Content::FOCUS) { "#{Regexp.last_match(1)}#{range}" }, {}, [], from.to_i, finish)
              end
            end
          end
        end
        blocks = mark.call(parts)
        classes = slide.attributes["classes"]
        settings = {} #: settings
        key = slide.attributes["id"].to_s
        if key.match?(/\A[a-z0-9]+(?:-[a-z0-9]+)*\z/) && !keys.include?(key)
          settings[:key] = key
          keys << key
        end
        row, columns = columns(blocks)
        steps = (0..count).map { |step| row && columns ? slots(blocks, row, columns, step, options) : body(blocks, step, options) }.chunk_while { |a, b| a == b }.map(&:first)
        steps = Slidev::Content.together(steps)
        steps = steps.drop_while(&:empty?) if slide.title.to_s.empty? && steps.any? { |step| !step.empty? }
        title = prose(slide.title.to_s, options).strip
        if columns
          settings[:layout] = "columns"
          settings[:widths] = widths(columns) if widths(columns)
        elsif classes.include?("center") || options["center"] == true || (slide.level == 1 && steps.all?(&:empty?)) then settings[:layout] = "center"
        elsif title.empty? && steps.none? { |text| Slidev.titled?(text) } then settings[:layout] = "untitled"
        end
        settings.merge!(background(slide.attributes))
        settings[:font_size] = 24 if classes.include?("smaller") || options["smaller"] == true
        settings[:reveal] = true if steps.one? && incremental?(slide.blocks, options["incremental"] == true)
        settings[:draft] = true if slide.attributes["visibility"] == "hidden"
        settings[:transition] = "morph" if morph
        steps = Marp.arrange(steps, settings)
        return if title.empty? && steps.all?(&:empty?) && !settings[:background]

        texts = steps.map { |text| [("#{'#' * slide.level} #{title}" unless title.empty?), text].compact.reject(&:empty?).join("\n\n") }
        first, *rest = texts
        [("<!-- #{JSON.generate(settings)} -->\n" unless settings.empty?), [[first, note(slide.blocks, options)].reject { |part| part.to_s.empty? }.join("\n\n"), *rest].join("\n\n+++\n\n"), "\n"].join
      end
      private_class_method :slide

      # A part must not disappear before the last part inside it was on the slide.
      def self.latest(blocks, from) = blocks.map { |block| latest(block.children, block.from) }.push(from).max.to_i
      private_class_method :latest

      def self.shown?(block, step) = block.from <= step && (block.until || (step + 1)) > step
      private_class_method :shown?

      def self.notes?(block) = block.kind == :div && block.attributes["classes"].include?("notes")
      private_class_method :notes?

      def self.note(blocks, options)
        texts = [] #: Array[String]
        find = ->(list) { list.each { |block| notes?(block) ? texts << render(block.children, 0, options).strip : find.call(block.children) } }
        find.call(blocks)
        text = texts.join("\n\n").gsub("-->", "→").strip
        text.empty? ? "" : "<!--\n#{text}\n-->"
      end
      private_class_method :note

      def self.incremental?(blocks, inherited)
        blocks.any? do |block|
          classes = block.attributes["classes"].to_a
          now = classes.include?("incremental") || (inherited && !classes.intersect?(%w[nonincremental notes]))
          block.kind == :text ? now && block.text.match?(/^(?:[-*+]|\d+[.)])[ \t]/) : incremental?(block.children, now)
        end
      end
      private_class_method :incremental?

      # Returns the place and the columns of the only row of two or three columns. Empty columns only add space.
      def self.columns(blocks)
        rows = blocks.each_index.select do |index|
          block = blocks.fetch(index)
          block.kind == :div && (block.attributes["classes"].include?("columns") || block.attributes["layout-ncol"])
        end
        return unless rows.one?

        found = blocks.fetch(rows.fetch(0)).children.reject { |block| block.kind == :text && block.text.strip.empty? }
        found = found.reject { |block| block.kind == :div && block.children.all? { |child| child.kind == :text && child.text.strip.empty? } }
        [rows.fetch(0), found] if found.size.between?(2, 3) && found.all? { |block| block.kind == :div }
      end
      private_class_method :columns

      def self.widths(columns)
        shares = columns.map { |block| block.attributes["width"].to_s[/\A(\d+)(?:\.\d+)?%\z/, 1].to_i }
        return unless shares.all?(&:positive?) && shares.uniq.size > 1

        divisor = shares.reduce(:gcd)
        shares.map { |share| share / divisor }.then { |parts| parts.join(":") if parts.all? { |part| part < 100 } }
      end
      private_class_method :widths

      # Text above the columns starts the left one, and text below them ends the right one.
      def self.slots(blocks, row, columns, step, options)
        before, after = [blocks.take(row), blocks.drop(row + 1)].map { |part| body(part, step, options) }
        texts = columns.map { |column| shown?(column, step) ? body(column.children, step, options) : "" }
        texts[0] = [before.to_s, texts.fetch(0)].reject(&:empty?).join("\n\n")
        texts[-1] = [texts.fetch(-1), after.to_s].reject(&:empty?).join("\n\n")
        names = texts.size == 3 ? %w[left middle right] : %w[left right]
        names.zip(texts).reject { |_, text| text.to_s.empty? }.map { |name, text| Marp.group(name, text.to_s) }.join("\n\n")
      end
      private_class_method :slots

      def self.body(blocks, step, options) = Marp::Html.convert(render(blocks, step, options)).gsub(/#{FENCE}|\n{3,}/) { |found| found.start_with?("\n") ? "\n\n" : found }.sub(/\A(?:[ \t]*\n)+/, "").rstrip.encode("UTF-8")
      private_class_method :body

      def self.render(blocks, step, options)
        blocks.select { |block| shown?(block, step) }.map do |block|
          case block.kind
          when :text then prose(block.text, options)
          when :code then "#{code(block.text, options)}\n"
          when :ready then "#{block.text}\n"
          else
            alert = block.attributes["classes"].filter_map { |name| name[/\Acallout-(\w+)\z/, 1] }.first
            text = render(block.children, step, options)
            "\n#{ALERTS.include?(alert) ? quote(alert.to_s, block.attributes['title'], text.strip) : text}\n"
          end
        end.join("\n")
      end
      private_class_method :render

      def self.quote(kind, title, text)
        heading = text[/\A\#{1,6}[ \t]+([^\n]+)\n?/, 1]
        text = text.sub(/\A[^\n]*\n?/, "") if heading
        ["[!#{kind.upcase}] #{title || heading}".rstrip, *text.strip.lines(chomp: true)].map { |line| "> #{line}".rstrip }.join("\n")
      end
      private_class_method :quote

      def self.prose(text, options)
        # A rule inside a div would start another slide in Suada.
        text = text.gsub(/^(?:-[ \t]*){3,}$/, "").gsub(/^(\#{1,6}[ \t][^\n]*?)[ \t]*#{BRACES}[ \t]*$/, '\1').gsub(/^[ \t]*\{[.#][^{}\n]*\}[ \t]*$/, "")
        text.gsub(INLINE) do |found|
          match = Regexp.last_match || raise
          if match[:code] || match[:math] then found
          elsif match[:short] then shortcode(match[:short].to_s, match[:value].to_s.strip, found, options)
          elsif (small = match[:sub] || match[:sup])
            tag = match[:sub] ? "sub" : "sup"
            "<#{tag}>#{small}</#{tag}>"
          elsif match[:image] && match[:src]
            image(match, match.pre_match.match?(/(?:\A|\n)[ \t]*\z/) && match.post_match.match?(/\A[ \t]*(?:\n|\z)/))
          elsif match[:src] then "[#{prose(match[:text].to_s, options)}](#{match[:src]}#{match[:title]})"
          elsif match[:braces]
            inner = prose(match[:text].to_s, options)
            attributes(match[:braces])["classes"].include?("mark") ? "==#{inner}==" : inner
          else "#{match[:image]}[#{prose(match[:text].to_s, options)}]"
          end
        end
      end
      private_class_method :prose

      def self.shortcode(name, value, found, options)
        case name
        when "fa", "bi", "iconify", "pagebreak" then ""
        when "meta"
          *parents, key = value.split(".")
          result = parents.reduce(options) { |part, name| part[name].is_a?(Hash) ? part[name] : {} }[key.to_s]
          result.is_a?(String) ? result : found
        when "youtube" then "[YouTube](https://www.youtube.com/watch?v=#{value[/\A\S+/]})"
        when "video"
          url = value[/\A["']?([^\s"']+)/, 1]
          "#{'!' unless url&.match?(%r{\Ahttps?://})}[#{value[/\btitle="([^"\[\]]+)"/, 1] || 'Video'}](#{url})"
        else found
        end
      end
      private_class_method :shortcode

      def self.image(match, alone)
        found = attributes(match[:braces])
        caption = plain(match[:text])
        size = %w[width height].filter_map do |side|
          number, unit = found[side].to_s.match(/\A(\d+(?:\.\d+)?)(px|%|in|cm|mm|pt)?\z/)&.captures
          "#{side}=#{unit == '%' ? "#{number}%" : "#{(number.to_f * PIXELS.fetch(unit.to_s)).round}px"}" if number
        end
        title = match[:title] || (%( "#{caption.tr('"', "'")}") if alone && !caption.empty?)
        "![#{plain(found.fetch('fig-alt', caption))}](#{match[:src].to_s.sub(%r{\A/(?!/)}, '')}#{title})#{"{#{size.join(' ')}}" unless size.empty?}"
      end
      private_class_method :image

      def self.echo(options)
        chunk = options["knitr"]["opts_chunk"] if options["knitr"].is_a?(Hash)
        [options["execute"], options, chunk].filter_map { |part| part["echo"]&.to_s if part.is_a?(Hash) }.first.to_s
      end
      private_class_method :echo

      def self.code(text, options)
        # Three braces show a shortcode instead of running it.
        first, *lines = text.gsub(/\{(\{\{<[^{}\n]*>\}\})\}/, '\1').lines
        ticks, info = first.to_s.match(/\A([ \t]*`{3,})[ \t]*(.*?)[ \t]*\n?\z/)&.captures
        last = lines.pop.to_s
        info = info.to_s
        return lines.join if info.match?(/\A\{=html\}/)

        found = { "classes" => [info[/\A[\w+#.-]+/].to_s] }
        if (cell = CELL.match(info))
          own, lines = lines.partition { |line| line.match?(/\A[ \t]*(?:#|\/\/|%%|--)\|/) }
          written = own.to_h do |line|
            name, value = line.sub(/\A[ \t]*\S+?\|[ \t]*/, "").strip.split(/:[ \t]*/, 2)
            [name.to_s, value.to_s.delete(%q("'))]
          end
          found = found.merge(written)
          chart = Slidev::Mermaid.convert(lines.join) if cell[2] == "mermaid"
          return chart if chart

          # The audience edits and runs these cells, so they always show their code.
          live = cell[2].to_s.match?(/\A(?:webr|pyodide)\b/) && found["context"] != "setup" && !found.values_at("setup", "check").include?("true")
          echo = found["echo"] || cell[3].to_s[/\becho\s*=\s*(\w+)/, 1]&.downcase || (live ? "true" : echo(options))
          return "" unless !cell[1].to_s.empty? || cell[2] == "mermaid" || (%w[true fenced].include?(echo) && found["include"] != "false")

          found["classes"] = [{ "webr" => "r", "pyodide" => "python", "ojs" => "js" }.fetch(cell[2].to_s) { |name| name.sub(/\A(?:webr|pyodide)-/, "") }]
        elsif info.include?("{")
          found = attributes(info[/\{.*\}/]).then { |given| given.merge("classes" => [*found["classes"].reject(&:empty?), *given["classes"]]) }
        end
        language = found["classes"].first.to_s
        language = "" unless !language.empty? && Language.find(language)
        numbers = found["code-line-numbers"].to_s
        focus = numbers.split("|").map { |range| Slidev::Content.within(range.delete(" "), lines.size) }.map { |range| range.match?(/\A[1-9]/) ? range : "all" } if numbers.match?(/\A[\d|,\s-]+\z/)
        title = found["filename"].to_s.delete('"')
        parts = [("title=\"#{title}\"" unless title.empty?), ("focus=#{focus.join('|')}" if focus&.any? { |range| range != "all" }), ("lines" if numbers == "true")].compact
        "#{ticks}#{language}#{" {#{parts.join(' ')}}" unless parts.empty?}\n#{lines.join}#{last}"
      end
      private_class_method :code
    end
  end
end
