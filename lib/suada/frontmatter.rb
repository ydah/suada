# frozen_string_literal: true

require "json"
require "psych"
require_relative "source"
require_relative "plugins"
require_relative "attributes"
require_relative "planned_time"

module Suada
  module Frontmatter
    DEFAULTS = { aspect_ratio: "16:9", breaks: false, lang: "en", transition: "cut", notes: "legacy" }.freeze
    KEYS = %w[title author description footer logo page_numbers progress layouts css theme time aspect_ratio canvas breaks lang transition notes dispatch date syntax_version plugins trusted_html].freeze
    OTHER_TOOLS = {
      **{ "Marp" => %w[marp], "Slidev" => %w[highlighter lineNumbers drawings mdc colorSchema fonts themeConfig routerMode], "Quarto" => %w[format execute] }.flat_map do |tool, names|
        names.map { |name| [name, "run suada migrate DECK --from #{tool.downcase} -o NEW to convert a #{tool} deck"] }
      end.to_h,
      "paginate" => "did you mean 'page_numbers'?", **%w[size ratio aspect].to_h { |name| [name, "did you mean 'aspect_ratio'?"] },
      "style" => "put the rules in css/local.css next to the deck, and set a theme such as theme: light to keep the other styles",
      **%w[font fontFamily font-family mainfont].to_h { |name| [name, "set font-family in a CSS file next to the deck, such as css/local.css, and set a theme such as theme: light to keep the other styles"] },
      "header" => "use footer; there is no setting for text at the top", "math" => "remove this line; $x^2$ and $$x^2$$ need no setting",
      "headingDivider" => "remove this line and write --- between slides", "layout" => 'write <!-- {"layout":"center"} --> at the start of the slide',
      "background" => 'write <!-- {"background":"photo.jpg"} --> at the start of the slide', "subtitle" => "write it below the heading of the first slide"
    }.freeze
    CANVASES = {
      "16:9" => [1280, 720].freeze, "4:3" => [960, 720].freeze,
      "9:16" => [720, 1280].freeze, "1:1" => [720, 720].freeze, "a4" => [595, 842].freeze
    }.freeze
    VALUES = {
      aspect_ratio: "use one of: #{CANVASES.keys.join(', ')}, or set canvas such as canvas: 1600x1000", canvas: "write WIDTHxHEIGHT in pixels, such as 1280x720",
      dispatch: "use strict or ranked", breaks: "use true or false", page_numbers: "use true, false or total", progress: "use true or false", footer: "write some text", logo: "write the path of an image, such as images/logo.svg", date: "write a date such as 2026-12-05", lang: "use a language tag such as ja or en-GB",
      syntax_version: "use 1", theme: "write the name in lowercase, such as dark", transition: "write the name in lowercase, such as fade", title: "write some text", author: "write a name", description: "write a sentence about the deck"
    }.freeze
    TEXT = %w[title author description footer].freeze
    FLAT = "write settings as flat key: value pairs"
    NAMES = "separate the names with spaces, as in %s: %s"
    LANGUAGE_TAG = /\A(?:
      (?:[a-z]{2,3}(?:-[a-z]{3}){0,3}|[a-z]{4,8})(?:-[a-z]{4})?(?:-(?:[a-z]{2}|\d{3}))?
      (?:-(?:[a-z\d]{5,8}|\d[a-z\d]{3}))*(?:-[0-9a-wy-z](?:-[a-z\d]{2,8})+)*
      (?:-x(?:-[a-z\d]{1,8})+)? | x(?:-[a-z\d]{1,8})+
      | i-(?:ami|bnn|default|enochian|hak|klingon|lux|mingo|navajo|pwn|tao|tay|tsu)
      | en-gb-oed|sgn-(?:be-fr|be-nl|ch-de)
    )\z/ix

    # Settings, code and addresses say nothing about the language. Speaker notes must not change the slides.
    NOT_PROSE = %r{\A---$.*?^---$|^(```+|~~~+).*?^\1|<!--.*?-->|`[^`\n]*`|\]\([^)\n]*\)|https?://\S+}m

    # A page in the wrong language gets the wrong voice from a screen reader. Chinese has no hiragana.
    def self.language(text)
      return DEFAULTS.fetch(:lang) unless text.match?(/\p{Hiragana}/)

      prose = text.gsub(NOT_PROSE, "")
      prose.match?(/\p{Hiragana}/) && prose.scan(/[\p{Hiragana}\p{Katakana}\p{Han}]/).size > prose.scan(/[a-z]+/i).size ? "ja" : DEFAULTS.fetch(:lang)
    end

    def self.parse(source)
      setting_lines = {} #: Hash[Symbol, Integer]
      lines = source.lines
      settings = DEFAULTS.merge(lang: language(lines.join), lines: setting_lines, body_start_line: 1) #: settings
      return settings unless lines.first&.chomp == "---"

      finish = lines.each_index.find { |i| i.positive? && lines[i].chomp == "---" }
      fail_at(source, 1, "unclosed frontmatter", "add a closing --- line") unless finish
      settings[:body_start_line] = finish + 2
      contents = lines[1...finish].to_a.join
      document = Psych.parse(contents)
      mapping = document.root if document
      return settings unless mapping

      reject(source, 1, "frontmatter must be a flat mapping") unless mapping.is_a?(Psych::Nodes::Mapping)
      errors = [] #: Array[BuildError]
      mapping.children.each_slice(2) do |key, node|
        line = (key || raise).start_line.to_i + 2
        fail_at(source, line, "expected a setting name") unless key.is_a?(Psych::Nodes::Scalar)
        name = key.value
        unless KEYS.include?(name)
          help = OTHER_TOOLS.fetch(name) { Hint.near(name, KEYS, "use one of: #{KEYS.join(', ')}") }
          fail_at(source, line, "unknown setting '#{name}'", help, code: "SU0102")
        end
        name = name.to_sym
        fail_at(source, line, "duplicate setting '#{name}'") if setting_lines.key?(name)
        help = rewrite(lines[line - 1])
        help ||= format(NAMES, name, node.children.filter_map { |item| item.value if item.is_a?(Psych::Nodes::Scalar) }.join(" ")) if %i[plugins trusted_html].include?(name) && node.is_a?(Psych::Nodes::Sequence)
        fail_at(source, line, "expected a scalar for '#{name}'", help || FLAT) unless node.is_a?(Psych::Nodes::Scalar) && !node.tag
        fail_at(source, line, "YAML does not read this value of '#{name}' as text", help) if help && node.value.empty? && !node.quoted
        setting_lines[name] = line
        settings[name] = value_for(name, node.value, source, line)
      rescue BuildError => e
        errors << e
      end
      raise BuildErrors.new(errors) unless errors.empty?

      if settings.fetch(:plugins, []).empty? && !Attributes::TRANSITIONS.include?(settings.fetch(:transition))
        fail_at(source, setting_lines.fetch(:transition), "invalid value for 'transition': #{settings.fetch(:transition)}",
                Hint.transition(settings.fetch(:transition), Attributes::TRANSITIONS))
      end
      settings
    rescue Psych::SyntaxError => e
      reject(source, e.line.to_i, "invalid frontmatter: #{e.problem}")
    end

    # YAML can report the line before or after the wrong one, so look for a setting that is invalid on its own.
    def self.reject(source, line, message)
      rows = source.lines.drop(1).take_while { |row| row.chomp != "---" }
      index = rows.index { |row| rewrite(row) && !valid?(row) }
      fail_at(source, index ? index + 2 : line + 1, message, (rewrite(rows.fetch(index)) if index) || FLAT)
    end

    def self.valid?(row)
      document = Psych.parse(row)
      !!document && document.root.is_a?(Psych::Nodes::Mapping)
    rescue Psych::SyntaxError
      false
    end

    # Suggests how to write a line that YAML rejects or reads in another way, such as title: Part 1: Tea.
    def self.rewrite(row)
      name, colon, value = /\A(\w+)(:\s+|:|\s*：\s*)(\S.*?)\s*\z/.match(row.to_s)&.captures
      return unless name && value && KEYS.include?(name)
      return "write a colon and a space after the name: #{name}: #{value}" unless colon.to_s.match?(/\A:\s/)

      %(put the value in quotes: #{name}: #{JSON.generate(value[/\A(['"])(.*)\1\z/, 2] || value)}) if TEXT.include?(name)
    end

    def self.value_for(name, raw, source, line)
      case name
      when :plugins, :trusted_html
        names = raw.split
        fail_at(source, line, "invalid or duplicate plugin name", format(NAMES, name, raw.split(/[\s,、，]+/).uniq.join(" "))) unless names.uniq == names && names.all? { |name| Plugins::NAME.match?(name) }
        return names.freeze
      when :time
        return PlannedTime.parse(raw) || fail_at(source, line, "invalid time '#{raw}'", "use minutes or a duration such as 1h30m")
      when :transition
        return raw if Plugins::NAME.match?(raw)
      when :aspect_ratio
        return raw if CANVASES.key?(raw)
      when :canvas
        dimensions = /\A([1-9][0-9]*)x([1-9][0-9]*)\z/.match(raw)
        if dimensions
          canvas = [dimensions[1].to_i, dimensions[2].to_i] #: [Integer, Integer]
          return canvas.freeze
        end
      when :dispatch
        return raw if %w[strict ranked].include?(raw)
      when :syntax_version
        return 1 if raw == "1"
      when :theme
        return raw if /\A[a-z0-9][a-z0-9-]*\z/.match?(raw)

        fail_at(source, line, "invalid value for 'theme': #{raw}", "write css: #{raw} to use a CSS file") if raw.end_with?(".css")
      when :date
        return raw if /\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z/.match?(raw)

        year, month, day = /\A(\d{4})[\/.年-](\d{1,2})[\/.月-](\d{1,2})日?\z/.match(raw)&.captures
        fail_at(source, line, "invalid value for 'date': #{raw}", format("did you mean '%s-%02d-%02d'?", year, month.to_i, day.to_i)) if year
      when :lang
        # jp is the country. No language has this code.
        return raw.sub(/\Ajp(?=-|\z)/i, "ja") if LANGUAGE_TAG.match?(raw)
      when :notes
        return raw if %w[legacy step].include?(raw)

        fail_at(source, line, "invalid notes mode '#{raw}'", "choose legacy or step")
      when :breaks, :page_numbers, :progress
        return raw == "true" if %w[false true].include?(raw)
        return raw if name == :page_numbers && raw == "total"
      when :title, :author, :description, :footer
        text = raw.split.join(" ")
        return text unless text.empty?
      when :layouts, :css, :logo
        return raw unless raw.strip.empty? || raw.include?("\0")
      else
        raise ArgumentError, "unhandled setting #{name}"
      end
      fail_at(source, line, "invalid value for '#{name}': #{raw}", VALUES.fetch(name, FLAT))
    end

    def self.fail_at(source, line, message, help = FLAT, **diagnostic)
      raise BuildError.new(kind: :frontmatter, file: source.path, line:, message:, help:, **diagnostic)
    end
    private_class_method :fail_at, :value_for, :reject, :valid?
  end
end
