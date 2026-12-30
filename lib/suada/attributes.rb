# frozen_string_literal: true

require "strscan"
require_relative "errors"

module Suada
  module Attributes
    TRANSITIONS = %w[cut fade morph].freeze
    KEY = /\A[a-z0-9-]+\z/
    NAME = /[a-z][a-z0-9-]*/
    DOUBLE = /"((?:\\.|[^"\\])*)"/
    SINGLE = /'([^']*)'/
    HELP = "use supported space-separated attributes inside braces"
    BARE = /[^\s"'{}]+/
    WORDS = /[^\s"'{}=]+(?:\s+[^\s"'{}=]+)*(?=\s|\z)/

    def self.parse(text, allowed:, file:, line:)
      scanner = StringScanner.new(text.strip)
      attrs = {} #: settings
      quotes = nil #: String?
      fail_at(file, line, "empty attributes") if scanner.eos?
      until scanner.eos?
        rest = quotes && scanner.check(WORDS)
        help = rest ? %(put quotes around a value with spaces, as in #{quotes} #{rest}") : nil
        name = scanner.scan(NAME)&.to_sym
        fail_at(file, line, "expected an attribute name", help || "use one of: #{allowed.keys.join(', ')}") unless name
        fail_at(file, line, "duplicate attribute '#{name}'") if attrs.key?(name)
        type = allowed[name]
        fail_at(file, line, "unsupported attribute '#{name}'", Hint.near(name, allowed.keys.map(&:to_s), help || "use one of: #{allowed.keys.join(', ')}")) unless type
        value = if !scanner.scan(/=/) then true
                elsif scanner.scan(DOUBLE) then (scanner[1] || raise).gsub(/\\(["\\])/, '\1')
                elsif scanner.scan(SINGLE) then scanner[1] || raise
                elsif scanner.scan(BARE) then scanner.matched || raise
                else fail_at(file, line, "expected a value for '#{name}'")
                end
        attrs[name] = coerce(name, value, type, file, line)
        quotes = (%(#{name}="#{value}) if type == :string && !scanner.matched.to_s.start_with?('"', "'"))
        fail_at(file, line, "expected a space after '#{name}'") unless scanner.eos? || scanner.skip(/\s+/)
      end
      attrs
    end

    def self.coerce(name, value, type, file, line)
      case type
      when :flag then return true if value == true
      when :string then return value if value.is_a?(String) && !value.strip.empty?
      when :key then return value if value.is_a?(String) && KEY.match?(value)
      when Array then return value if value.is_a?(String) && type.include?(value)
      when Range
        if value.is_a?(String) && /\A\d+\z/.match?(value)
          integer = value.to_i
          return integer if type.cover?(integer)
        end
      end
      help = case type
             when :flag then "write #{name} without a value"
             when :key
               if value == true then "write #{name}=NAME"
               elsif value.to_s.match?(/[,、，\u3000]/) then "put an ordinary space and no comma between two attributes"
               else "use lowercase ASCII letters, digits and hyphens, as in #{name}=first-part"
               end
             when Array then "use one of: #{type.join(', ')}"
             when Range then "use a whole number from #{type.begin} to #{type.end}"
             else %(give it a value, as in #{name}="value")
             end
      fail_at(file, line, "invalid value for '#{name}'", help)
    end

    def self.fail_at(file, line, message, help = HELP)
      raise BuildError.new(kind: :parse, file:, line:, message:, help:)
    end
    private_class_method :coerce, :fail_at
  end
end
