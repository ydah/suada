# frozen_string_literal: true

module Suada
  class LSP
    class Keys
      Token = Data.define(:kind, :name, :start, :finish, :definition)
      ATTRS = /([a-z][a-z0-9-]*)=(?:"((?:\\.|[^"\\])*)"|'([^']*)'|([^\s{}'"]+))/
      attr_reader :tokens

      def initialize(text, css)
        @tokens = []
        if css
          css_rules(Crass::Parser.new(text).parse_component_values)
        else
          markdown(text)
        end
      end

      private

      def markdown(text)
        lines = text.lines
        excluded = {} #: Hash[Integer, bool]
        code_headers = Set.new #: Set[Integer]
        literal = Hash.new { |h, k| h[k] = [] } #: Hash[Integer, Array[Range[Integer]]]
        Commonmarker.parse(text).walk do |node|
          pos = node.source_position
          first, last = pos.fetch(:start_line), pos.fetch(:end_line)
          if %i[code_block html_block].include?(node.type)
            (first..last).each { |n| excluded[n] = true }
            if node.type == :code_block && lines.fetch(first - 1, "").match?(/\A {0,3}(?:`{3,}|~{3,})/)
              code_headers << first
            elsif node.type == :html_block && first == last && lines.fetch(first - 1, "").match?(/\A\s*<!--\s*\{/)
              excluded.delete(first)
            end
          elsif node.type == :code
            (first..last).each do |n|
              literal[n] << ((n == first ? pos[:start_column] - 1 : 0)...(n == last ? pos[:end_column] : lines.fetch(n - 1, "").bytesize))
            end
          end
        end
        offset = 0
        lines.each_with_index do |line, i|
          start = offset
          offset += line.length
          next if excluded[i + 1] && !code_headers.include?(i + 1)
          if line.match?(/\A\s*<!--\s*\{/)
            match = /"key"\s*:\s*"([a-z0-9-]+)"/.match(line)
            add(:slide, match[1].to_s, start + match.begin(1).to_i, true) if match
            next
          end
          line.scan(Parser::InlineSpans::BODY) do
            body = Regexp.last_match || raise
            opening = body.begin(0).to_i
            next if literal[i + 1].any? { |r| r.cover?(line[0...opening].to_s.bytesize) }
            prefix = line[0...opening].to_s
            next unless code_headers.include?(i + 1) || prefix.match?(/\A:::\s*\z|(?<!\\)\]\z/)
            attributes(body[1].to_s, start + body.begin(1).to_i)
          end
        end
      end

      def attributes(body, offset)
        body.scan(ATTRS) do
          match = Regexp.last_match || raise
          name = match[1]
          next unless %w[k from call].include?(name)
          group = (2..4).find { |i| match[i] } || raise
          value = match[group] || raise
          next unless /\A[a-z0-9-]+(?:\s+[a-z0-9-]+)*\z/.match?(value)
          value.scan(/[a-z0-9-]+/) do |key|
            add(:element, key.to_s, offset + match.begin(group).to_i + (Regexp.last_match || raise).begin(0).to_i, name == "k")
          end
        end
      end

      def css_rules(nodes)
        prelude = [] #: Array[Crass::node]
        nodes.each do |node|
          if node[:node] == :semicolon
            prelude.clear
          elsif node[:node] == :simple_block && node[:start] == "{"
            first = prelude.find { |item| !%i[whitespace comment].include?(item[:node]) }
            css_selectors(prelude) if first && first[:node] != :at_keyword
            css_rules(node[:value]) if first && (first[:node] != :at_keyword || Theme::Stylesheet::GROUP_RULES.include?(first[:value]))
            prelude.clear
          else
            prelude << node
          end
        end
      end

      def css_selectors(nodes)
        nodes.each do |node|
          if node[:node] == :function
            css_selectors(node[:value])
          elsif node[:node] == :simple_block && node[:start] == "["
            name, operator, value, *rest = node[:value].reject { |n| %i[whitespace comment].include?(n[:node]) }
            next unless rest.empty? && operator&.[](:value) == "=" && value
            kind = { "data-slide-key" => :slide, "data-k" => :element }[name[:value].to_s.downcase]
            raw = value[:raw].to_s
            key = value[:value].to_s
            next unless kind && Attributes::KEY.match?(key) && [key, %("#{key}"), "'#{key}'"].include?(raw)
            add(kind, key, value[:pos] + (raw == key ? 0 : 1), false)
          end
        end
      end

      def add(kind, key, start, definition)
        tokens << Token.new(kind, key, start, start + key.length, definition)
      end
    end
  end
end
