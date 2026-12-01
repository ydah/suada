# frozen_string_literal: true

module Suada
  class Parser
    class SlotFence
      Segment = Data.define(:slot, :line, :text)

      def self.split(lines, first, protected_lines, file)
        segments = []
        slot = nil
        start = first
        buffer = +""
        lines.each_with_index do |raw, i|
          number = first + i
          text = raw.chomp
          if !text.start_with?(":::") || protected_lines.include?(number)
            buffer << raw
            next
          end

          segments << Segment.new(slot, start, buffer) if slot || !buffer.empty?
          buffer = +""
          if (match = /\A:::\s*\{\s*slot=([a-z0-9-]+)\s*\}\s*\z/.match(text))
            fail_at(file, number, "nested slot group") if slot
            slot = match[1]
          elsif text.strip == ":::"
            fail_at(file, number, "closing ::: without an open slot group") unless slot
            slot = nil
          else
            fail_at(file, number, "unsupported slot fence '#{text}'")
          end
          start = number + 1
        end
        fail_at(file, start - 1, "unclosed slot group '#{slot}'") if slot
        segments << Segment.new(nil, start, buffer) unless buffer.empty?
        segments
      end

      def self.fail_at(file, line, message)
        raise BuildError.new(kind: :parse, file:, line:, message:, help: "pair ::: {slot=name} and ::: within the same slide, without a slide separator")
      end
      private_class_method :fail_at
    end
  end
end
