# frozen_string_literal: true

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
end
