# frozen_string_literal: true

require "json"
require_relative "../attributes"
require_relative "../planned_time"

module Suada
  class Parser
    module PageSettings
      KEYS = %w[key first_step layout section time skip draft transition variant background footer reveal].freeze

      def self.parse(comment, file, line, transitions = Attributes::TRANSITIONS)
        fields = JSON.parse(comment)
        invalid = fields.keys - KEYS
        error(file, line, "unknown page setting '#{invalid.first}'", Hint.near(invalid.fetch(0), KEYS, "use one of: #{KEYS.join(', ')}")) unless invalid.empty?
        fields.each do |name, value|
          valid = case name
                  when "first_step" then value.is_a?(String) && /\A[a-z][a-z0-9-]*\z/.match?(value)
                  when "key", "variant" then value.is_a?(String) && Attributes::KEY.match?(value)
                  when "transition" then transitions.include?(value)
                  when "section", "layout", "background" then value.is_a?(String) && !value.strip.empty?
                  when "skip", "draft", "footer", "reveal" then [true, false].include?(value)
                  when "time" then !PlannedTime.parse(value).nil?
                  else raise ArgumentError, "unhandled setting #{name}"
                  end
          error(file, line, "invalid value for '#{name}'") unless valid
        end
        if fields.key?("section") != fields.key?("time")
          error(file, line, "section and time must appear together")
        end
        if fields["draft"] && (fields["skip"] || fields.key?("section"))
          error(file, line, "a draft slide cannot be skipped or start a section")
        end
        fields["time"] = PlannedTime.parse(fields["time"]) if fields.key?("time")
        fields.transform_keys(&:to_sym)
      rescue JSON::ParserError
        error(file, line, "invalid JSON in page settings")
      end

      def self.error(file, line, message, help = "write one JSON object in a standalone HTML comment")
        raise BuildError.new(kind: :parse, file:, line:, message:, help:)
      end
      private_class_method :error
    end
  end
end
