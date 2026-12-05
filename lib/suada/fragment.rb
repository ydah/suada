# frozen_string_literal: true

module Suada
  module Fragment
    def self.title(parts)
      parts.filter_map { |part| part if part.is_a?(Heading) }.min_by(&:level)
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

    class Heading < Data.define(:line, :level, :inline_html, :text)
      def kind = :heading
      def html = "<h#{level}>#{inline_html}</h#{level}>\n"
    end

    class Paragraph < Data.define(:line, :html)
      def kind = :paragraph
    end
    class List < Data.define(:line, :html)
      def kind = :list
    end
    class Blockquote < Data.define(:line, :html)
      def kind = :blockquote
    end
    class Table < Data.define(:line, :html)
      def kind = :table
    end

    class Code < Data.define(:line, :lang, :source, :attrs)
      def kind = :code
      def html = nil
    end

    class Image < Data.define(:line, :alt, :src)
      def kind = :image
      def html = nil
    end

    Callout = Data.define(:line, :targets, :tone, :below, :inline_html)

    class SlotGroup < Data.define(:line, :slot, :children)
      def kind = :slot_group
      def html = nil
    end
  end
end
