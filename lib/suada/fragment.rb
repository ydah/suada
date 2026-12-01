# frozen_string_literal: true

module Suada
  module Fragment
    Heading = Data.define(:line, :level, :inline_html, :text) do
      def kind = :heading
      def html = "<h#{level}>#{inline_html}</h#{level}>\n"
    end

    Paragraph = Data.define(:line, :html) { def kind = :paragraph }
    List = Data.define(:line, :html) { def kind = :list }
    Blockquote = Data.define(:line, :html) { def kind = :blockquote }
    Table = Data.define(:line, :html) { def kind = :table }

    Code = Data.define(:line, :lang, :source) do
      def kind = :code
      def html = nil
    end

    Image = Data.define(:line, :alt, :src) do
      def kind = :image
      def html = nil
    end

    SlotGroup = Data.define(:line, :slot, :children) do
      def kind = :slot_group
      def html = nil
    end
  end
end
