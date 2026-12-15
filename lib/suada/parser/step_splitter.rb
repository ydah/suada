# frozen_string_literal: true

require_relative "../attributes"

module Suada
  class Parser
    module StepSplitter
      OPTIONS = { carry: :flag, name: :string, auto: 0..60_000, stagger: 0..5000, layout: :string, transition: Attributes::TRANSITIONS }.freeze

      def self.each(lines, first, protected_lines, file, transitions = Attributes::TRANSITIONS)
        start = 0
        number = 1
        attrs = {} #: settings
        lines.each_with_index do |raw, i|
          next unless raw.start_with?("+++") && !protected_lines.include?(first + i)

          yield lines[start...i].to_a, first + start, number, attrs
          number += 1
          raise_error(file, first + i, number, "slide exceeds 200 steps") if number > 200
          match = /\A\+\+\+[ \t]*(?:\{(.*)\})?[ \t]*\z/.match(raw.chomp)
          raise_error(file, first + i, number, "invalid step separator") unless match
          begin
            attrs = match[1] ? Attributes.parse(match[1], allowed: OPTIONS.merge(transition: transitions), file:, line: first + i) : {}
          rescue BuildError => e
            raise e.with_slide(nil, nil, number)
          end
          start = i + 1
        end
        yield lines[start..].to_a, first + start, number, attrs
      end

      def self.raise_error(file, line, number, message)
        raise BuildError.new(kind: :parse, file:, line:, step_number: number, message:, help: "start each step with +++ and optional attributes")
      end
      private_class_method :raise_error
    end
  end
end
