# frozen_string_literal: true

require "date"
require "json"
require "psych"
require_relative "marp"
require_relative "slidev/content"

module Suada
  module Migration
    # Rewrites what has an equivalent. HTML that only adds a style goes, and check reports the rest.
    module Slidev
      CENTERED = /\A(?:cover|intro|center|section|statement|fact|quote|end)\z/
      RATIOS = %w[16:9 4:3 9:16 1:1].freeze
      SLOT = /^::([\w-]+)::[ \t]*$/
      HEADING = /\A\#{1,6}\s/

      def self.convert(source)
        root = split(source.text)
        head = root.first&.first || {}
        slides = import(root, source.dir, "", source.path)
        defaults = head["defaults"].is_a?(Hash) ? head["defaults"] : {} #: Hash[String, untyped]
        slides = slides.map.with_index { |(meta, body, base), index| [{ "layout" => ("cover" if index.zero?) }.compact.merge(defaults, meta), Content.new(body, source.dir, base)] }
        titles = titles(slides)
        body = slides.map { |meta, content| slide(meta, content, titles) }.join("\n---\n\n")
        "---\n#{settings(head).join}#{"plugins: qr\n" if body.match?(/^```qr$/)}---\n\n#{body}"
      end

      # Returns the depth and the title of each slide in the table of contents.
      def self.titles(slides)
        levels = [] #: Array[Integer]
        found = slides.filter_map do |meta, content|
          next if %w[hide disabled hideInToc].any? { |name| meta[name] }

          marks, title = content.steps.last.to_s.gsub(Content::FENCE, "").match(/^(\#{1,6})[ \t]+(.+)$/)&.captures
          title = Content.new(meta["title"], ".", "").steps.last if meta["title"].is_a?(String)
          title = title.to_s.gsub(/!\[[^\]]*\]\([^)]*\)(?:\{[^}]*\})?|\[\^[^\]]+\]|<br>/, " ").split.join(" ")
          next if title.empty?

          level = (meta["level"].is_a?(Integer) ? meta["level"] : marks.to_s.size).clamp(1, 6)
          levels.pop while levels.any? && levels.fetch(-1) >= level
          levels << level
          [levels.size, title] #: [Integer, String]
        end
        found.uniq
      end
      private_class_method :titles

      # Slidev reads the lines after a separator as settings when the next line is not empty.
      def self.split(text)
        lines = text.delete_prefix("\uFEFF").lines
        slides = [] #: Array[[Hash[String, untyped], String]]
        meta = {} #: Hash[String, untyped]
        body = [] #: Array[String]
        fence = nil #: String?
        comment = false
        index = 0
        while (line = lines[index])
          if fence
            fence = nil if line.strip.delete_prefix(fence).delete("`").empty? && line.strip.start_with?(fence)
          elsif !comment && line.start_with?("---")
            slides << [meta, body.join] unless index.zero?
            meta, body = {}, []
            finish = ((index + 1)...lines.size).find { |row| lines[row].to_s.rstrip == "---" } unless line[3] == "-" || lines[index + 1].to_s.strip.empty?
            if finish && (found = mapping(lines[(index + 1)...finish].to_a.join))
              meta = found
              index = finish
            end
            index += 1
            next
          elsif !comment && (open = line[/\A\s*(`{3,})/, 1]) && lines.drop(index + 1).any? { |row| row.strip.start_with?(open) }
            fence = open
          else
            last = line.scan(/<!--|-->/).last
            comment = last == "<!--" if last
          end
          body << line
          index += 1
        end
        slides << [meta, body.join]
      end

      def self.mapping(text)
        value = Psych.safe_load(text, permitted_classes: [Date, Time, Symbol], aliases: true)
        value if value.is_a?(Hash)
      rescue Psych::Exception
        nil
      end

      def self.titled?(text) = text.gsub(Content::FENCE, "").match?(/^\#{1,6}\s/)

      def self.import(slides, dir, base, path, seen = [])
        result = [] #: Array[[meta, String, String]]
        slides.each do |meta, body|
          name = meta["src"]
          next result << [meta, body, base] unless name.is_a?(String)
          next if meta["hide"] || meta["disabled"]

          name, numbers = name.split("#", 2)
          file = name.to_s.start_with?("/") ? name.to_s.delete_prefix("/") : Pathname(File.join(base, name.to_s)).cleanpath.to_s
          full = File.join(dir, file)
          unless !file.start_with?("..") && File.file?(full) && !seen.include?(file)
            raise BuildError.new(kind: :asset, message: "cannot import slides from '#{meta['src']}'", file: path, help: "put the file inside the deck directory, or remove its src line")
          end

          found = split(Source.read(full).text)
          if numbers
            ranges = numbers.split(",").map { |part| part.to_i..part[/\d+\z/].to_i }
            found = found.select.with_index(1) { |_, number| ranges.any? { |range| range.cover?(number) } }
          end
          found[0] = [found[0][0].merge(meta.except("src")), found[0][1]] unless found.empty?
          folder = File.dirname(file)
          result.concat(import(found, dir, folder == "." ? "" : folder, path, [*seen, file]))
        end
        result
      end
      private_class_method :import

      def self.settings(head)
        ratio = head["aspectRatio"].to_s.tr("/", ":")
        rows = { title: head["title"], author: head["author"] }.select { |_, value| value.is_a?(String) }
        rows = rows.merge(theme: head["colorSchema"] == "dark" ? "dark" : "light")
        rows = rows.merge(aspect_ratio: ratio) if RATIOS.include?(ratio)
        rows = rows.merge(transition: "fade") if head["transition"].to_s.match?(/\Afade\b/)
        rows.map { |name, value| "#{name}: #{%i[theme transition].include?(name) ? value : JSON.generate(value)}\n" }
      end
      private_class_method :settings

      def self.slide(meta, content, titles)
        layout = meta["layout"].to_s
        # Themes have more layouts with a photo, such as intro-image and one-half-img.
        photo = meta["image"].is_a?(String) && layout.match?(/image|img/)
        side = layout[/\bimage-(left|right)\b/, 1] || ("right" if layout.include?("half")) if photo
        columns = layout.match?(/\Atwo-cols/) || content.steps.first.to_s.match?(/^::(?:left|right)::/)
        steps = content.steps.map do |text|
          text = text.gsub(/^<Toc (\d+) (\d+)>$/) do
            first = [$1.to_i, 1].max
            last = $2.to_i.zero? ? 6 : $2.to_i
            titles.filter_map { |depth, title| "#{'  ' * (depth - first)}- #{title}" if depth.between?(first, last) }.join("\n")
          end
          text = "#{text.rstrip}\n\n[#{meta['url']}](#{meta['url']})" if layout.start_with?("iframe") && meta["url"]
          next slots(text) if columns

          text = text.gsub(SLOT, "").strip
          side ? Marp.columns(text, side, content.resolve(meta["image"])) : text
        end
        settings = {} #: settings
        settings[:key] = meta["routeAlias"] if meta["routeAlias"].to_s.match?(/\A[a-z0-9]+(?:-[a-z0-9]+)*\z/)
        if columns || side then settings[:layout] = "columns"
        elsif CENTERED.match?(layout) then settings[:layout] = "center"
        elsif steps.none? { |text| titled?(text) } then settings[:layout] = "untitled"
        end
        steps = Marp.arrange(steps, settings)
        background = layout == "image" ? meta["image"] : meta["background"] || (meta["image"] if photo && !side)
        if (color = Colors.hex(background.to_s)) then settings[:background] = color
        elsif background.to_s.match?(%r{\A[^\s()#]*[./][^\s()]*\z})
          settings[:background] = content.resolve(background)
          # Slidev darkens the photo of a cover.
          settings[:dim] = true if %w[cover intro].include?(layout)
        end
        settings[:reveal] = true if content.reveal?
        settings[:draft] = true if meta["hide"] || meta["disabled"]
        first, *rest = steps
        [("<!-- #{JSON.generate(settings)} -->\n" unless settings.empty?), [[first, content.note].reject { |part| part.to_s.empty? }.join("\n\n"), *rest].join("\n\n+++\n\n"), "\n"].join
      end
      private_class_method :slide

      def self.slots(text)
        start, *rest = text.split(SLOT)
        parts = rest.each_slice(2).to_h { |name, body| [name.to_s, body.to_s.strip] }
        title, body = start.to_s.strip.then { |part| part.match?(HEADING) ? part.split("\n", 2) : [nil, part] }
        right = parts.delete("right")
        left = [body.to_s.strip, *parts.values].reject(&:empty?).join("\n\n")
        [title, *{ "left" => left, "right" => right.to_s }.reject { |_, part| part.empty? }.map { |name, part| Marp.group(name, part) }].compact.join("\n\n")
      end
      private_class_method :slots
    end
  end
end
