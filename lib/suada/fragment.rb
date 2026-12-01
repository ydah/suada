# frozen_string_literal: true

module Suada
  module Fragment
    def self.title(parts)
      parts.select { |part| part.kind == :heading }.min_by(&:level)
    end

    def self.destination(part, title)
      return "title" if part.equal?(title)

      case part.kind
      in :slot_group then part.slot
      in :code then "code"
      in :image then :image
      in :paragraph | :heading | :list | :blockquote | :table then "body"
      end
    end

    Heading = Data.define(:line, :level, :inline_html, :text) do
      def kind = :heading
      def html = "<h#{level}>#{inline_html}</h#{level}>\n"
    end

    Paragraph = Data.define(:line, :html) { def kind = :paragraph }
    List = Data.define(:line, :html) { def kind = :list }
    Blockquote = Data.define(:line, :html) { def kind = :blockquote }
    Table = Data.define(:line, :html) { def kind = :table }

    Code = Data.define(:line, :lang, :source, :attrs) do
      def kind = :code
      def html = nil
    end

    Image = Data.define(:line, :alt, :src) do
      def kind = :image
      def html = nil
    end

    Callout = Data.define(:line, :targets, :tone, :below, :inline_html)

    SlotGroup = Data.define(:line, :slot, :children) do
      def kind = :slot_group
      def html = nil
    end
  end
end
