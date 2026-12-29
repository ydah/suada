# frozen_string_literal: true

require "strscan"
require_relative "../../flowchart"

module Suada
  module Migration
    module Slidev
      # Turns a Mermaid flowchart or sequence diagram into the table of a component, and a mind map into a tree.
      module Mermaid
        HEAD = /\A\s*(?:graph|flowchart)(?:[ \t]+(TD|TB|LR))?[ \t]*(?:;|\n)/
        STYLE = /\A(?:style|classDef|class|linkStyle|click)\s/
        NODE = /([\p{L}\p{N}_]+)(?:\[\[(.+?)\]\]|\[\((.+?)\)\]|\(\[(.+?)\]\)|\(\((.+?)\)\)|\{\{(.+?)\}\}|\[(.+?)\]|\((.+?)\)|\{(.+?)\}|>(.+?)\])?(?::::\w+)?\s*/m
        LINK = /(<)?(?:--+|==+|-\.+-?)(?:>\s*\|([^|]*)\||>|(?!>)\s*([^\s>|-][^>|]*?)\s*(?:--+|==+|\.+-)>)\s*/m
        LABEL = /"[^"]*"|\[[^\[\]]*\]|\([^()]*\)|\{[^{}]*\}|\|[^|]*\|/m

        PERSON = /\A(?:participant|actor)\s+(.+?)(?:\s+as\s+(.+))?\z/
        MESSAGE = /\A([^:<>]+?)\s*--?(?:>>?|[x)])\s*[+-]?\s*([^:<>]+?)\s*:\s*(.+)\z/
        NOTE = /\Anote\s+(?:over|left\s+of|right\s+of)\s+[^:]+:\s*(.+)\z/i

        TOPIC = /\A[^()\[\]{}]*(?:\(\((.+)\)\)|\)\)(.+)\(\(|\{\{(.+)\}\}|\((.+)\)|\)(.+)\(|\[(.+)\])\z/

        # Returns nil for a chart that the component cannot show in the same way.
        def self.convert(code)
          code = code.gsub(/%%[^\n]*/, "")
          return sequence(code.lines.map(&:strip).reject(&:empty?).drop(1)) if code.match?(/\A\s*sequenceDiagram[ \t]*\n/)
          return mindmap(code.lines.drop_while { |line| line.strip.empty? }.drop(1)) if code.match?(/\A\s*mindmap[ \t]*\n/)

          head = HEAD.match(code) || return
          names = {} #: Hash[String, String]
          arrows = [] #: Array[[String, String, String]]
          # A line break or a semicolon inside a label does not end the statement.
          lines = head.post_match.scan(/(?:#{LABEL}|[^;\n])+/).map { |line| line.to_s.strip }
          return unless lines.all? { |line| line.empty? || STYLE.match?(line) || statement(line, names, arrows) }

          used = arrows.flat_map { |from, to, _| [from, to] }.uniq
          texts = names.slice(*used).values
          pairs = arrows.map { |from, to, _| [from, to] }
          return if arrows.empty? || used.size < names.size || texts.map { |text| text.gsub("<br>", " ") }.uniq.size < texts.size || texts.size > Flowchart::BOXES
          return if pairs.uniq.size < pairs.size || pairs.any? { |from, to| from == to } || [*texts, *arrows.map(&:last)].any? { |text| text.gsub("<br>", "").match?(/<\w/) }

          rows = arrows.map { |from, to, label| "| #{names.fetch(from)} | #{names.fetch(to)} | #{label} |\n" }
          "::: {use=flowchart#{' variant=down' if head[1]&.start_with?('T')}}\n| From | To | Label |\n| --- | --- | --- |\n#{rows.join}:::"
        end

        # The component has no place for notes, so they stand below it.
        def self.sequence(lines)
          names = {} #: Hash[String, String]
          rows = [] #: Array[Array[String]]
          notes = [] #: Array[String]
          known = lines.all? do |line|
            case line
            when PERSON then names[$1.to_s] = text($2 || $1).gsub("<br>", " ")
            when NOTE then notes << text($1)
            when MESSAGE then rows << [$1.to_s, $2.to_s, text($3)]
            when /\A(?:autonumber|(?:de)?activate\s.+)\z/ then true
            end
          end
          order = rows.flat_map { |row| row.take(2) }.uniq
          return if !known || rows.empty? || rows.any? { |from, to, _| from == to } || (names.keys - order).any?

          rows = rows.map { |from, to, message| [names.fetch(from.to_s, from), names.fetch(to.to_s, to), message] }
          return if rows.flat_map { |row| row.take(2) }.uniq.size < order.size || [*rows.flatten, *notes].any? { |text| text.to_s.gsub("<br>", "").match?(/<\w/) }

          notes = notes.map { |note| "- #{note}" } if notes.size > 1
          "::: {use=sequence}\n| From | To | Message |\n| --- | --- | --- |\n#{rows.map { |row| "| #{row.join(' | ')} |\n" }.join}:::#{"\n\n#{notes.join("\n")}" if notes.any?}"
        end
        private_class_method :sequence

        # A topic belongs to the last one above it with a smaller indent.
        def self.mindmap(lines)
          indents = [] #: Array[Integer]
          rows = lines.filter_map do |line|
            topic = line.strip
            next if topic.empty? || topic.start_with?(":::", "::icon")

            indent = line[/\A\s*/].to_s.size
            indents.pop while indents.any? && indents.fetch(-1) >= indent
            label = text(unquote(TOPIC.match(topic)&.captures&.compact&.first || topic).to_s.delete_prefix("`").delete_suffix("`"))
            # Markdown would read these as a list, heading or quote in the item.
            label = label.sub(/\A(\d+)(?=[.)](?:\s|\z))/, "\\1\\\\").sub(/\A(?=[-+*#>]+(?:\s|\z))/, "\\")
            row = [indents.size, label] #: [Integer, String]
            indents << indent
            row
          end
          return if rows.count { |depth, _| depth.zero? } != 1 || rows.any? { |_, label| label.empty? || label.gsub("<br>", "").match?(/<\w/) }

          "::: {use=tree variant=right}\n#{rows.map { |depth, label| "#{'  ' * depth}- #{label}\n" }.join}:::"
        end
        private_class_method :mindmap

        def self.statement(line, names, arrows)
          scanner = StringScanner.new(line)
          before = group(scanner, names) || return
          until scanner.eos?
            scanner.scan(LINK) || return
            both, label = scanner[1], text(unquote(scanner[2] || scanner[3]))
            after = group(scanner, names) || return
            before.product(after) do |from, to|
              arrows << [from.to_s, to.to_s, label]
              arrows << [to.to_s, from.to_s, ""] if both
            end
            before = after
          end
          true
        end
        private_class_method :statement

        def self.group(scanner, names)
          found = [] #: Array[String]
          loop do
            scanner.scan(NODE) || return
            id = scanner[1].to_s
            label = (2..10).filter_map { |index| scanner[index] }.first
            names[id] = text(unquote(label)) if label
            names[id] ||= id
            found << id
            break unless scanner.scan(/&\s*/)
          end
          found
        end
        private_class_method :group

        def self.text(label)
          label.to_s.strip.gsub(/\s+/, " ").gsub(%r{\s*(?:<br\s*/?>|\\n)\s*}i, "<br>").gsub("|", "\\|")
        end
        private_class_method :text

        # Quotes around a whole label of a flowchart are not part of its text.
        def self.unquote(label) = label.to_s[/\A\s*"(.*)"\s*\z/m, 1] || label
        private_class_method :unquote
      end
    end
  end
end
