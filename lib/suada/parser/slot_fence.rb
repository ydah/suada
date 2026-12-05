# frozen_string_literal: true

require_relative "../attributes"

module Suada
  class Parser
    class SlotFence
      class Segment < Data.define(:attrs, :line, :text)
        def slot = attrs[:slot]
      end
      OPTIONS = { slot: :key, call: :string, tone: :key, below: :flag }.freeze

      def self.split(lines, first, protected_lines, file)
        segments = [] #: Array[Segment]
        attrs = {} #: settings
        start = first
        buffer = +""
        lines.each_with_index do |raw, i|
          number = first + i
          text = raw.chomp
          if !text.start_with?(":::") || protected_lines.include?(number)
            buffer << raw
            next
          end

          segments << Segment.new(attrs, start, buffer) unless attrs.empty? && buffer.empty?
          buffer = +""
          if text.strip == ":::"
            fail_at(file, number, "closing ::: without an open group") if attrs.empty?
            attrs = {}
          elsif (match = /\A:::\s*\{(.*)\}\s*\z/.match(text))
            fail_at(file, number, "nested slot or callout group") unless attrs.empty?
            attrs = Attributes.parse(match[1], allowed: OPTIONS, file:, line: number)
            if attrs.key?(:call) && !attrs.key?(:slot)
              targets = attrs[:call].split
              fail_at(file, number, "invalid call target") unless targets.all? { |target| Attributes::KEY.match?(target) }
              attrs[:call] = targets
            elsif attrs.keys != [:slot]
              fail_at(file, number, "expected one slot or call group")
            end
          else
            fail_at(file, number, "unsupported fence '#{text}'")
          end
          start = number + 1
        end
        fail_at(file, start - 1, "unclosed #{attrs[:call] ? 'callout' : 'slot'} group") unless attrs.empty?
        segments << Segment.new({}, start, buffer) unless buffer.empty?
        segments
      end

      def self.fail_at(file, line, message)
        raise BuildError.new(kind: :parse, file:, line:, message:, help: "pair an opening fence with ::: within the same step")
      end
      private_class_method :fail_at
    end
  end
end
