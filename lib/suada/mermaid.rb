# frozen_string_literal: true

require "strscan"
require_relative "flowchart"

module Suada
  # Turns a Mermaid diagram into the table of a component, and a mind map into a tree. The result is Markdown.
  module Mermaid
    HEAD = /\A\s*(?:graph|flowchart)(?:[ \t]+(TD|TB|LR))?[ \t]*(?:;|\n)/
    GROUP = /\Asubgraph\s+(?:([\p{L}\p{N}_-]+)\s*\[\s*(.+?)\s*\]|(.+))\z/
    STYLE = /\A(?:style|classDef|class|linkStyle|click)\s/
    NODE = /([\p{L}\p{N}_]+)(?:\[\[(.+?)\]\]|\[\((.+?)\)\]|\(\[(.+?)\]\)|\(\((.+?)\)\)|\{\{(.+?)\}\}|\[(.+?)\]|\((.+?)\)|\{(.+?)\}|>(.+?)\])?(?::::\w+)?\s*/m
    LINK = /(<)?(?:--+|==+|-\.+-?)(?:>\s*\|([^|]*)\||>|(?!>)\s*([^\s>|-][^>|]*?)\s*(?:--+|==+|\.+-)>)\s*/m
    LABEL = /"[^"]*"|\[[^\[\]]*\]|\([^()]*\)|\{[^{}]*\}|\|[^|]*\|/m

    PERSON = /\A(?:participant|actor)\s+(.+?)(?:\s+as\s+(.+))?\z/
    MESSAGE = /\A([^:<>]+?)\s*(--?)(?:>>?|[x)])\s*[+-]?\s*([^:<>]+?)\s*:\s*(.+)\z/
    NOTE = /\Anote\s+(?:over|left\s+of|right\s+of)\s+[^:]+:\s*(.+)\z/i

    STATE = /\Astate\s+"([^"]+)"\s+as\s+([\p{L}\p{N}_]+)\z/
    ABOUT = /\A([\p{L}\p{N}_]+)\s*:\s*(.+)\z/
    CHANGE = /\A(\[\*\]|[\p{L}\p{N}_]+)\s*-->\s*(\[\*\]|[\p{L}\p{N}_]+)\s*(?::\s*(.+))?\z/
    SHARE = /\A"([^"]+)"\s*:\s*(\d+(?:\.\d+)?)\z/

    TOPIC = /\A[^()\[\]{}]*(?:\(\((.+)\)\)|\)\)(.+)\(\(|\{\{(.+)\}\}|\((.+)\)|\)(.+)\(|\[(.+)\])\z/

    # Returns nil for a chart that the component cannot show in the same way, and yields the first statement at fault, if there is one.
    def self.convert(code, &unknown)
      code = code.gsub(/%%\{.*?\}%%|%%[^\n]*/m, "")
      return sequence(code.lines.map(&:strip).reject(&:empty?).drop(1), &unknown) if code.match?(/\A\s*sequenceDiagram[ \t]*\n/)
      return mindmap(code.lines.drop_while { |line| line.strip.empty? }.drop(1)) if code.match?(/\A\s*mindmap[ \t]*\n/)
      return states(code.lines.map(&:strip).reject(&:empty?).drop(1), &unknown) if code.match?(/\A\s*stateDiagram(?:-v2)?[ \t]*\n/)
      return pie(code.strip.lines.map(&:strip).reject(&:empty?), &unknown) if code.match?(/\A\s*pie\b/)

      head = HEAD.match(code) || (return refuse(code.strip, &unknown))
      names = {} #: Hash[String, String]
      arrows = [] #: Array[[String, String, String]]
      # A line break or a semicolon inside a label does not end the statement.
      lines = head.post_match.scan(/(?:#{LABEL}|[^;\n])+/).map { |line| line.to_s.strip }
      groups = {} #: Hash[String, Array[String]]
      ids = [] #: Array[String]
      open = nil #: String?
      known = lines.all? do |line|
        next true if line.empty? || STYLE.match?(line)
        if open && line.match?(/\A(?:end|direction\s+\w+)\z/)
          open = nil if line == "end"
          next true
        end

        if !open && (match = GROUP.match(line))
          title = open = text(unquote(match[2] || match[3]))
          ids << (match[1] || unquote(match[3])).to_s
          next refuse(line, &unknown) if title.empty? || groups.key?(title)

          next groups[title] = []
        end
        found = {} #: Hash[String, String]
        next refuse(line, &unknown) if line.start_with?("subgraph") || !statement(line, found, arrows)

        found.each { |id, label| names[id] = label if label != id || !names.key?(id) }
        # A box belongs to the first group that mentions it.
        groups.fetch(open).concat(found.keys - groups.values.flatten) if open
        true
      end
      return if !known || open || names.keys.intersect?(ids) || groups.values.any?(&:empty?)

      flowchart(names, arrows, head[1]&.start_with?("T"), groups)
    end

    def self.flowchart(names, arrows, down, groups = {})
      used = arrows.flat_map { |from, to, _| [from, to] }.uniq
      texts = names.slice(*used).values
      pairs = arrows.map { |from, to, _| [from, to] }
      return if arrows.empty? || used.size < names.size || texts.map { |text| text.gsub("<br>", " ") }.uniq.size < texts.size || texts.size > Flowchart::BOXES
      return if pairs.uniq.size < pairs.size || [*texts, *arrows.map(&:last), *groups.keys].any? { |text| text.gsub("<br>", "").match?(/<\w/) }

      rows = arrows.map { |from, to, label| "| #{names.fetch(from)} | #{names.fetch(to)} | #{label} |\n" }
      list = groups.map { |title, ids| "- #{item(title)}\n#{ids.map { |id| "  - #{item(names.fetch(id))}\n" }.join}" }
      "::: {use=flowchart#{' variant=down' if down}}\n| From | To | Label |\n| --- | --- | --- |\n#{rows.join}#{"\n" if groups.any?}#{list.join}:::"
    end
    private_class_method :flowchart

    # A filled circle stands for the start, and one in a ring for the end.
    def self.states(lines, &unknown)
      names = {} #: Hash[String, String]
      arrows = [] #: Array[[String, String, String]]
      down = nil #: bool?
      known = lines.all? do |line|
        case line
        when /\Adirection\s+(TB|TD|LR)\z/ then [down = $1 != "LR"]
        when STATE then names[$2.to_s] = text($1)
        when CHANGE
          from, to, label = $1 == "[*]" ? "●" : $1.to_s, $2 == "[*]" ? "◉" : $2.to_s, text($3)
          [from, to].each { |name| names[name] ||= name }
          arrows << [from, to, label]
        when ABOUT then names[$1.to_s] = text($2)
        when STYLE then true
        else refuse(line, &unknown)
        end
      end
      flowchart(names, arrows, down) if known
    end
    private_class_method :states

    def self.pie(lines, &unknown)
      title = lines.first.to_s.delete_prefix("pie").strip.delete_prefix("showData").strip
      lines = lines.drop(1)
      title = lines.shift.to_s if title.empty? && lines.first&.start_with?("title ")
      rows = lines.map { |line| (match = SHARE.match(line)) ? "| #{text(match[1])} | #{match[2]} |\n" : (return refuse(line, &unknown)) }
      "::: {use=breakdown}\n| #{text(title.delete_prefix('title '))} | |\n| --- | --- |\n#{rows.join}:::" if rows.any?
    end
    private_class_method :pie

    # The component has no place for notes, so they stand below it.
    def self.sequence(lines, &unknown)
      names = {} #: Hash[String, String]
      rows = [] #: Array[Array[String]]
      notes = [] #: Array[String]
      known = lines.all? do |line|
        case line
        when PERSON then names[$1.to_s] = text($2 || $1).gsub("<br>", " ")
        when NOTE then notes << text($1)
        when MESSAGE then rows << [$1.to_s, $3.to_s, text($4), $2 == "--" && $1 != $3 ? "reply" : ""]
        when /\A(?:autonumber|(?:de)?activate\s.+)\z/ then true
        else refuse(line, &unknown)
        end
      end
      order = rows.flat_map { |row| row.take(2) }.uniq
      return if !known || order.size < 2 || (names.keys - order).any?

      rows = rows.map { |from, to, *rest| [names.fetch(from.to_s, from), names.fetch(to.to_s, to), *rest] }
      head = ["From", "To", "Message", "Line"]
      rows, head = rows.map { |row| row.take(3) }, head.take(3) if rows.all? { |row| row.last.to_s.empty? }
      return if rows.flat_map { |row| row.take(2) }.uniq.size < order.size || [*rows.flatten, *notes].any? { |text| text.to_s.gsub("<br>", "").match?(/<\w/) }

      notes = notes.map { |note| "- #{note}" } if notes.size > 1
      "::: {use=sequence}\n| #{head.join(' | ')} |\n#{'| --- ' * head.size}|\n#{rows.map { |row| "| #{row.join(' | ')} |\n" }.join}:::#{"\n\n#{notes.join("\n")}" if notes.any?}"
    end
    private_class_method :sequence

    def self.refuse(statement)
      yield statement if block_given?
      nil
    end
    private_class_method :refuse

    # A topic belongs to the last one above it with a smaller indent.
    def self.mindmap(lines)
      indents = [] #: Array[Integer]
      rows = lines.filter_map do |line|
        topic = line.strip
        next if topic.empty? || topic.start_with?(":::", "::icon")

        indent = line[/\A\s*/].to_s.size
        indents.pop while indents.any? && indents.fetch(-1) >= indent
        label = text(unquote(TOPIC.match(topic)&.captures&.compact&.first || topic).to_s.delete_prefix("`").delete_suffix("`"))
        row = [indents.size, item(label)] #: [Integer, String]
        indents << indent
        row
      end
      return if rows.count { |depth, _| depth.zero? } != 1 || rows.any? { |_, label| label.empty? || label.gsub("<br>", "").match?(/<\w/) }

      "::: {use=tree variant=right}\n#{rows.map { |depth, label| "#{'  ' * depth}- #{label}\n" }.join}:::"
    end
    private_class_method :mindmap

    # Markdown would read these as a list, heading or quote in the item of a list.
    def self.item(label) = label.sub(/\A(\d+)(?=[.)](?:\s|\z))/, "\\1\\\\").sub(/\A(?=[-+*#>]+(?:\s|\z))/, "\\")
    private_class_method :item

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
