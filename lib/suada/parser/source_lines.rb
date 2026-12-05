# frozen_string_literal: true

module Suada
  class Parser
    module SourceLines
      # Match an attribute of an actual opening tag, including quoted attributes containing ">".
      ATTRIBUTE = /(<[a-z][\w:-]*(?:\s+[^\s=<>\/"']+(?:="[^"]*"|='[^']*')?)*?\s+data-suada-line=")(\d+)"/i
      module_function

      def html(text, delta)
        return text unless text.include?(" data-suada-line=")
        text.gsub(ATTRIBUTE) { "#{$1}#{$2.to_i + delta}\"" }
      end

      def slide(source, delta)
        settings = source.settings
        settings = settings.merge(line: settings.fetch(:line) + delta) if settings[:line]
        steps = source.steps.map do |step|
          callouts = step.callouts.map { |c| c.with(line: c.line + delta, inline_html: html(c.inline_html, delta)) }
          step.with(line: step.line + delta, callouts:, fragments: step.fragments.map { |fragment| part(fragment, delta) })
        end
        footnotes = {} #: Footnotes::definitions
        source.footnotes.each { |id, definition| footnotes[id] = [definition[0] + delta, definition[1]] }
        source.with(line: source.line + delta, steps:, settings:, footnotes: footnotes.freeze,
                    speaker_notes: source.speaker_notes.map { |note| note.with(line: note.line + delta) }.freeze)
      end

      def part(fragment, delta)
        line = fragment.line + delta
        case fragment
        when Fragment::SlotGroup, Fragment::Component
          fragment.with(line:, children: fragment.children.map { |child| part(child, delta) })
        when Fragment::Heading
          fragment.with(line:, inline_html: html(fragment.inline_html, delta))
        when Fragment::Paragraph, Fragment::List, Fragment::Blockquote, Fragment::Table
          fragment.with(line:, html: html(fragment.html, delta))
        else
          fragment.with(line:)
        end
      end

    end
  end
end
