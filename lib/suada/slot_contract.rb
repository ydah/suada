# frozen_string_literal: true

module Suada
  ACCEPTS = {
    inline: %i[heading], blocks: %i[heading paragraph list blockquote table], list: %i[list],
    code: %i[code], image: %i[image], text: []
  }.transform_values(&:freeze).freeze

  class Arity < Data.define(:min, :max)
    RANGES = { "1" => [1, 1], "0..1" => [0, 1], "1..*" => [1, nil], "0..*" => [0, nil] }.freeze

    def self.parse(raw) = new(*RANGES.fetch(raw))
    def allows?(count) = count >= min && (max.nil? || count <= max)
    def to_s = RANGES.key([min, max])
  end

  SlotContract = Data.define(:name, :accepts, :arity, :line)
  Layout = Data.define(:name, :html, :slots, :file, :keys)
end
