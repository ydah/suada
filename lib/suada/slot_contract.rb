# frozen_string_literal: true

module Suada
  ACCEPTS = {
    inline: %i[heading], blocks: %i[heading paragraph list blockquote table], list: %i[list],
    code: %i[code], image: %i[image], text: [] #: Array[Fragment::kind]
  }.transform_values(&:freeze).freeze

  class Arity < Data.define(:min, :max)
    RANGES = { "1" => [1, 1], "0..1" => [0, 1], "1..*" => [1, nil], "0..*" => [0, nil] }.freeze

    def self.parse(raw)
      min, max = RANGES.fetch(raw)
      new(min, max)
    end
    def allows?(count) = count >= min && (max.nil? || count <= max)
    def to_s = RANGES.key([min, max])
  end

  SlotContract = Data.define(:name, :accepts, :arity, :line)
  class Layout < Data.define(:name, :html, :slots, :file, :keys)
    def initialize(section: nil, **attributes)
      @section = section
      super(**attributes)
    end

    def copy_section
      section = @section
      return Nokogiri::HTML5.fragment(html).at_css("section") unless section

      section.dup(1, section.document.dup(0))
    end
  end
end
