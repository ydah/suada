# frozen_string_literal: true

module Suada
  ACCEPTS = {
    inline: %i[heading], blocks: %i[heading paragraph list blockquote table component], list: %i[list],
    code: %i[code], image: %i[image], media: %i[media], component: %i[component],
    table: %i[table], quote: %i[blockquote], text: [] #: Array[Fragment::kind]
  }.transform_values(&:freeze).freeze

  class Arity < Data.define(:min, :max)
    SYNTAX = /\A(0|[1-9][0-9]?)(?:\.\.(0|[1-9][0-9]?|\*))?\z/

    def self.parse(raw)
      match = SYNTAX.match(raw)
      return unless match

      min = match[1].to_i
      end_at = match[2]
      max = end_at == "*" ? nil : (end_at&.to_i || min)
      return if max && max < min

      new(min, max)
    end
    def allows?(count) = count >= min && (max.nil? || count <= max)
    def to_s = min == max ? min.to_s : "#{min}..#{max || '*'}"
  end

  class SlotContract < Data.define(:name, :accepts, :arity, :line)
    def initialize(rules: nil, label: nil, **attributes)
      @rules, @label = rules, label
      super(**attributes)
    end

    def accepts_part?(part, path)
      rules = @rules
      return accepts_kind?(part.kind) unless rules

      rules.any? do |rule|
        ACCEPTS.fetch(rule.base).include?(part.kind) && (!rule.predicate || rule.predicate.call(part))
      end
    rescue StandardError => e
      raise BuildError.plugin(path, part.line, "slot type '#{accepts_label}': #{e.message}")
    end

    def accepts_kind?(kind)
      types = accepts
      return ACCEPTS.fetch(types).include?(kind) if types.is_a?(Symbol)

      types.any? { |type| ACCEPTS.fetch(type).include?(kind) }
    end

    def accepts_label
      label = @label
      return label if label
      types = accepts
      types.is_a?(Array) ? types.join(" ") : types.to_s
    end
  end

  class Layout < Data.define(:name, :html, :slots, :file, :keys)
    EMPTY_PARTIALS = {} #: partials
    EMPTY_PARTIALS.freeze
    BINDINGS = %w[page total section title deck-title date].freeze

    attr_reader :partials

    def initialize(section: nil, partials: EMPTY_PARTIALS, **attributes)
      @section = section
      @partials = partials
      @binds_values = !section&.at_css("[data-bind]").nil?
      super(**attributes)
    end

    def copy_section
      section = @section
      return Nokogiri::HTML5.fragment(html).at_css("section") unless section

      section.dup(1, section.document.dup(0))
    end

    def priority = @section&.[]("data-priority").to_i
    def binds_values? = @binds_values
  end
end
