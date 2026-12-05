# frozen_string_literal: true

require "nokogiri"

module Suada
  class Parser
    module Footnotes
      # Parse all references together so CommonMark resolves definitions across steps and slot fences.
      def self.parse(lines, first, protected_lines, options)
        markdown = lines.map.with_index do |line, index|
          if line.start_with?(":::", "+++") && !protected_lines.include?(first + index)
            "<!-- -->\n"
          else
            line
          end
        end
        doc = Commonmarker.parse(markdown.join, options:)
        return unless doc.any? { |node| node.type == :footnote_definition }

        doc.group_by { |node| first + node.source_position[:start_line] - 1 }
      end

      class List < Fragment::List
      end

      def self.list(definitions, parts, callouts)
        html = fragment_html(parts) + callouts.map(&:inline_html).join
        references = links(html)
        selected = {} #: Hash[String, String]
        first = nil #: Integer?
        until references.empty?
          link = references.shift || raise
          id = link["href"].to_s.delete_prefix("#")
          next if selected.key?(id)
          line, content = definitions.fetch(id)
          first ||= line
          selected[id] = %(<li id="#{CGI.escapeHTML(id)}" value="#{link.text.to_i}">#{content}</li>)
          references.concat(links(content))
        end
        List.new(first, "<ol>#{selected.values.join}</ol>") if first
      end

      def self.links(html)
        return [] unless html.include?("data-footnote-ref")

        Nokogiri::HTML5.fragment(html).css("a[data-footnote-ref]").to_a
      end

      def self.fragment_html(parts)
        parts.map { |part| part.is_a?(Fragment::Component) ? fragment_html(part.children) : part.html }.join
      end
      private_class_method :links, :fragment_html
    end
  end
end
