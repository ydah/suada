# frozen_string_literal: true

require "cgi/escape"
require "strscan"

module Suada
  class Parser
    class MathML
      DELIMITERS = { "{" => "}", "(" => ")", "[" => "]" }.freeze
      SYMBOLS = { "alpha" => "α", "beta" => "β", "gamma" => "γ", "delta" => "δ", "theta" => "θ",
                  "pi" => "π", "sigma" => "σ", "times" => "×", "cdot" => "⋅", "pm" => "±",
                  "le" => "≤", "ge" => "≥", "neq" => "≠", "to" => "→", "infty" => "∞" }.freeze

      def initialize(source, file, line)
        @scanner = StringScanner.new(source)
        @file = file
        @line = line
      end

      def render(display)
        body = row(0)
        fail_at("unexpected '#{@scanner.peek(1)}' in math") unless @scanner.eos?
        %(<math display="#{display}"><mrow>#{body}</mrow></math>)
      end

      private

      def row(depth)
        result = +""
        loop do
          @scanner.skip(/\s+/)
          break if @scanner.eos? || @scanner.check(/[}\])]/)
          base = atom(depth)
          scripts = {} #: Hash[String, String]
          while (script = @scanner.scan(/\s*[_^]/))
            kind = script.strip
            fail_at("repeated '#{kind}' in math") if scripts.key?(kind)
            scripts[kind] = atom(depth + 1, single: true)
          end
          sub, sup = scripts.values_at("_", "^")
          result << if sub && sup then "<msubsup>#{base}#{sub}#{sup}</msubsup>"
                    elsif sub then "<msub>#{base}#{sub}</msub>"
                    elsif sup then "<msup>#{base}#{sup}</msup>"
                    else base
                    end
        end
        fail_at("empty math expression") if result.empty?
        result
      end

      def atom(depth, single: false)
        fail_at("math expression is nested too deeply", "use at most 64 levels of math groups") if depth > 64
        @scanner.skip(/\s+/)
        if (opening = @scanner.scan(/[{(\[]/))
          closing = DELIMITERS.fetch(opening)
          content = row(depth + 1)
          fail_at("missing '#{closing}' in math") unless @scanner.getch == closing
          content = "<mo>#{opening}</mo>#{content}<mo>#{closing}</mo>" unless opening == "{"
          return "<mrow>#{content}</mrow>"
        end
        if (command = @scanner.scan(/\\[a-zA-Z]+/))
          return "<mfrac>#{atom(depth + 1, single: true)}#{atom(depth + 1, single: true)}</mfrac>" if command == "\\frac"
          return "<msqrt>#{atom(depth + 1, single: true)}</msqrt>" if command == "\\sqrt"
          value = SYMBOLS.fetch(command.delete_prefix("\\")) do
            fail_at("unsupported math command '#{command}'", "use a supported math command or a Unicode symbol")
          end
        elsif (number = @scanner.scan(single ? /\d/ : /\d+(?:\.\d+)?/))
          return "<mn>#{number}</mn>"
        else
          value = @scanner.scan(/[\p{L}\p{Sm}+*\-\/=<>|!.,:]/)
          fail_at("expected a math symbol or group") unless value
        end
        tag = value.match?(/\p{L}/) ? "mi" : "mo"
        "<#{tag}>#{CGI.escapeHTML(value)}</#{tag}>"
      end

      def fail_at(message, help = "check the math delimiters, braces and script arguments")
        line = @line + @scanner.string.byteslice(0, @scanner.pos).to_s.count("\n")
        raise BuildError.new(kind: :parse, file: @file, line:, message:, help:)
      end
    end
  end
end
