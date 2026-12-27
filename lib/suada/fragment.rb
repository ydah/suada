# frozen_string_literal: true

require "cgi/escape"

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
      in :media then "media"
      in :image then :image
      in :paragraph | :heading | :list | :blockquote | :table | :component then "body"
      end
    end

    class Heading < Data.define(:line, :level, :inline_html, :text)
      def kind = :heading
      def html = "<h#{level}>#{inline_html}</h#{level}>\n"
    end

    class Paragraph < Data.define(:line, :html)
      def kind = :paragraph
    end
    class Definitions < Paragraph; end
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

    class Image < Data.define(:line, :alt, :src, :attrs)
      def kind = :image
      def html = nil

      def tag(src, attributes = "")
        styles = attrs.except(:href, :caption).map { |name, value| "#{name == :fit ? 'object-fit' : name}:#{value}" }
        style = %( style="#{styles.join(';')}") unless styles.empty?
        %(<img src="#{CGI.escapeHTML(src)}" alt="#{CGI.escapeHTML(alt)}"#{style}#{attributes}>)
      end
    end

    class Media < Data.define(:line, :alt, :src, :element, :play, :attrs)
      def initialize(line:, alt:, src:, element:, play:, attrs: {})
        attrs.freeze
        super
      end

      VIDEO = %w[.mp4 .webm .ogv].freeze
      AUDIO = %w[.mp3 .m4a .ogg .wav].freeze

      def self.element(src)
        extension = File.extname(src.delete("\0")).downcase
        return "video" if VIDEO.include?(extension)
        return "audio" if AUDIO.include?(extension)
      end

      def kind = :media
      def html = nil
    end

    Callout = Data.define(:line, :targets, :tone, :below, :inline_html)

    class Component < Data.define(:line, :name, :key, :children, :active, :variant, :style)
      def initialize(line:, name:, key:, children:, active: nil, variant: nil, style: nil) = super

      def kind = :component
      def html = nil
    end

    class SlotGroup < Data.define(:line, :slot, :children)
      def kind = :slot_group
      def html = nil
    end
  end
end
