# frozen_string_literal: true

require "psych"
require_relative "source"
require_relative "plugins"
require_relative "attributes"

module Suada
  module PlannedTime
    def self.parse(value)
      return unless value.is_a?(Integer) || value.is_a?(String)

      text = value.to_s
      return text.to_i * 60_000 if /\A[0-9]+\z/.match?(text)

      match = /\A(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s)?\z/.match(text)
      return if !match || text.empty?

      ((match[1].to_i * 3600) + (match[2].to_i * 60) + match[3].to_i) * 1000
    end
  end

  module Frontmatter
    DEFAULTS = { aspect_ratio: "16:9", breaks: false, lang: "en", transition: "cut", notes: "legacy" }.freeze
    KEYS = %w[layouts css theme time aspect_ratio canvas breaks lang transition notes dispatch date syntax_version plugins trusted_html].freeze
    CANVASES = {
      "16:9" => [1280, 720].freeze, "4:3" => [960, 720].freeze,
      "9:16" => [720, 1280].freeze, "1:1" => [720, 720].freeze, "a4" => [595, 842].freeze
    }.freeze
    LANGUAGE_TAG = /\A(?:
      (?:[a-z]{2,3}(?:-[a-z]{3}){0,3}|[a-z]{4,8})(?:-[a-z]{4})?(?:-(?:[a-z]{2}|\d{3}))?
      (?:-(?:[a-z\d]{5,8}|\d[a-z\d]{3}))*(?:-[0-9a-wy-z](?:-[a-z\d]{2,8})+)*
      (?:-x(?:-[a-z\d]{1,8})+)? | x(?:-[a-z\d]{1,8})+
      | i-(?:ami|bnn|default|enochian|hak|klingon|lux|mingo|navajo|pwn|tao|tay|tsu)
      | en-gb-oed|sgn-(?:be-fr|be-nl|ch-de)
    )\z/ix

    def self.parse(source)
      setting_lines = {} #: Hash[Symbol, Integer]
      settings = DEFAULTS.merge(lines: setting_lines, body_start_line: 1) #: settings
      lines = source.lines
      return settings unless lines.first&.chomp == "---"

      finish = lines.each_index.find { |i| i.positive? && lines[i].chomp == "---" }
      fail_at(source, 1, "unclosed frontmatter", "add a closing --- line") unless finish
      settings[:body_start_line] = finish + 2
      contents = lines[1...finish].to_a.join
      document = Psych.parse(contents)
      mapping = document.root if document
      return settings unless mapping

      fail_at(source, 2, "frontmatter must be a flat mapping") unless mapping.is_a?(Psych::Nodes::Mapping)
      mapping.children.each_slice(2) do |key, node|
        line = (key || raise).start_line + 2
        fail_at(source, line, "expected a setting name") unless key.is_a?(Psych::Nodes::Scalar)
        name = key.value
        unless KEYS.include?(name)
          fail_at(source, line, "unknown setting '#{name}'", "use one of: #{KEYS.join(', ')}", code: "SU0102")
        end
        name = name.to_sym
        fail_at(source, line, "duplicate setting '#{name}'") if setting_lines.key?(name)
        fail_at(source, line, "expected a scalar for '#{name}'") unless node.is_a?(Psych::Nodes::Scalar) && !node.tag
        setting_lines[name] = line
        settings[name] = value_for(name, node.value, source, line)
      end
      if settings.fetch(:plugins, []).empty? && !Attributes::TRANSITIONS.include?(settings.fetch(:transition))
        fail_at(source, setting_lines.fetch(:transition), "invalid value for 'transition': #{settings.fetch(:transition)}")
      end
      settings
    rescue Psych::SyntaxError => e
      fail_at(source, e.line.to_i + 1, "invalid frontmatter: #{e.problem}")
    end

    def self.value_for(name, raw, source, line)
      case name
      when :plugins, :trusted_html
        names = raw.split
        fail_at(source, line, "invalid or duplicate plugin name") unless names.uniq == names && names.all? { |name| Plugins::NAME.match?(name) }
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
      when :date
        return raw if /\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z/.match?(raw)
      when :lang
        return raw if LANGUAGE_TAG.match?(raw)
      when :notes
        return raw if %w[legacy step].include?(raw)

        fail_at(source, line, "invalid notes mode '#{raw}'", "choose legacy or step")
      when :breaks
        return raw == "true" if %w[false true].include?(raw)
      when :layouts, :css
        return raw unless raw.strip.empty? || raw.include?("\0")
      else
        raise ArgumentError, "unhandled setting #{name}"
      end
      fail_at(source, line, "invalid value for '#{name}': #{raw}")
    end

    def self.fail_at(source, line, message, help = "write settings as flat key: value pairs", **diagnostic)
      raise BuildError.new(kind: :frontmatter, file: source.path, line:, message:, help:, **diagnostic)
    end
    private_class_method :fail_at, :value_for
  end
end
