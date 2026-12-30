# frozen_string_literal: true

require_relative "../attributes"

module Suada
  class Parser
    class SlotFence
      HELP = "pair an opening fence with ::: within the same step"
      COLUMNS_HELP = 'name the "columns" layout and put the content in ::: {slot=left} and ::: {slot=right}'
      # The boxes of other tools and the block quotes that stand for them.
      ALERTS = { "note" => "NOTE", "info" => "NOTE", "message" => "NOTE", "tip" => "TIP", "important" => "IMPORTANT", "warning" => "WARNING", "caution" => "CAUTION", "danger" => "CAUTION" }.freeze
      # Two colons before a group would show the line as text.
      FENCE = /\A(?::::|::?\s*\{\s*(?:slot|use|call)=)/
      Segment = Data.define(:attrs, :line, :text, :children)
      OPTIONS = { slot: :key, call: :string, tone: :key, below: :flag, use: :key, k: :key, active: :string, variant: :key, style: :key }.freeze

      def self.split(lines, first, protected_lines, file, directives = [])
        root = Segment.new({}, first, +"", [])
        stack = [root]
        start = first
        buffer = +""
        lines.each_with_index do |raw, i|
          number = first + i
          text = raw.chomp
          if protected_lines.include?(number) || !text.match?(FENCE)
            buffer << raw
            next
          end

          parent = stack.fetch(-1)
          parent.children << Segment.new({}, start, buffer, []) unless buffer.empty?
          buffer = +""
          if text.strip == ":::"
            fail_at(file, number, "closing ::: without an open group") if stack.one?
            stack.pop
          elsif (match = /\A:::\s*\{(?!\s*\.)(.*)\}\s*\z/.match(text))
            attrs = attributes(match[1], file, number, directives)
            if !stack.one? && (!attrs[:use] || parent.attrs[:call] || parent.attrs[:plugin_directive])
              fail_at(file, number, "nested slot or callout group")
            end
            if attrs[:use] && stack.count { |group| group.attrs[:use] } >= 3
              fail_at(file, number, "component nesting exceeds 3 levels")
            end
            group = Segment.new(attrs, number, "", [])
            parent.children << group
            stack << group
          else
            fail_at(file, number, "unsupported fence '#{text}'", help(text))
          end
          start = number + 1
        end
        unless stack.one?
          group = stack.fetch(-1)
          kind = group.attrs[:use] ? "component" : (group.attrs[:call] ? "callout" : "slot")
          fail_at(file, group.line, "unclosed #{kind} group")
        end
        root.children << Segment.new({}, start, buffer, []) unless buffer.empty?
        root.children
      end

      def self.attributes(text, file, number, directives)
        allowed = OPTIONS.dup
        directives.each { |name| allowed[name.to_sym] = :string }
        attrs = Attributes.parse(text, allowed:, file:, line: number)
        first = attrs.keys.first
        return { plugin_directive: first.to_s, value: attrs[first] } if attrs.one? && directives.include?(first.to_s)
        if attrs[:call] && (attrs.keys - %i[call tone below]).empty?
          targets = attrs[:call].split
          fail_at(file, number, "invalid call target") unless targets.all? { |target| Attributes::KEY.match?(target) }
          attrs[:call] = targets
        elsif attrs.keys != [:slot] && !(attrs[:use] && (attrs.keys - %i[use k active variant style]).empty?)
          fail_at(file, number, "expected one slot, component, or call group")
        end
        attrs
      end

      # The help for a word after the colons, as other tools write it.
      def self.help(text)
        name = text[/\buse[=:]\s*["']?([\w-]+)/, 1] || text[/\A:+\s*\{?\s*\.?([\w-]+)/, 1].to_s
        return "start a fence with three colons, as in ::: {use=steps}" unless text.match?(/\A:::(?!:)/)
        return "write ::: {use=#{name}}" if Components::STYLES.values.flatten.include?(name)
        return "write <!-- Text --> for a speaker note" if name.match?(/\Anotes?\z/)
        return "start the first line with > [!#{ALERTS.fetch(name.delete_prefix('callout-'))}] and the others with >" if ALERTS.key?(name.delete_prefix("callout-"))

        text.match?(/\b(?:col|left\b|right\b)/) ? COLUMNS_HELP : HELP
      end

      def self.fail_at(file, line, message, help = HELP)
        raise BuildError.new(kind: :parse, file:, line:, message:, help:)
      end
      private_class_method :attributes, :fail_at
    end
  end
end
