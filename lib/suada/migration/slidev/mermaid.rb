# frozen_string_literal: true

require "strscan"
require_relative "../../flowchart"

module Suada
  module Migration
    module Slidev
      # Turns a Mermaid flowchart into the table of a flowchart component.
      module Mermaid
        HEAD = /\A\s*(?:graph|flowchart)(?:[ \t]+(TD|TB|LR))?[ \t]*(?:;|\n)/
        STYLE = /\A(?:style|classDef|class|linkStyle|click)\s/
        NODE = /([\p{L}\p{N}_]+)(?:\[\[(.+?)\]\]|\[\((.+?)\)\]|\(\[(.+?)\]\)|\(\((.+?)\)\)|\{\{(.+?)\}\}|\[(.+?)\]|\((.+?)\)|\{(.+?)\}|>(.+?)\])?(?::::\w+)?\s*/m
        LINK = /(<)?(?:--+|==+|-\.+-?)(?:>\s*\|([^|]*)\||>|(?!>)\s*([^\s>|-][^>|]*?)\s*(?:--+|==+|\.+-)>)\s*/m
        LABEL = /"[^"]*"|\[[^\[\]]*\]|\([^()]*\)|\{[^{}]*\}|\|[^|]*\|/m

        # Returns nil for a chart that the component cannot show in the same way.
        def self.convert(code)
          code = code.gsub(/%%[^\n]*/, "")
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

        def self.statement(line, names, arrows)
          scanner = StringScanner.new(line)
          before = group(scanner, names) || return
          until scanner.eos?
            scanner.scan(LINK) || return
            both, label = scanner[1], text(scanner[2] || scanner[3])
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
            names[id] = text(label) if label
            names[id] ||= id
            found << id
            break unless scanner.scan(/&\s*/)
          end
          found
        end
        private_class_method :group

        def self.text(label)
          label.to_s.strip.delete_prefix('"').delete_suffix('"').gsub(/\s+/, " ").gsub(%r{\s*(?:<br\s*/?>|\\n)\s*}i, "<br>").gsub("|", "\\|")
        end
        private_class_method :text
      end
    end
  end
end
