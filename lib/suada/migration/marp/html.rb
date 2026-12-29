# frozen_string_literal: true

require_relative "../slidev/content"

module Suada
  module Migration
    module Marp
      # The Markdown of one slide without HTML tags. Everything that only Slidev reads stays as it is.
      class Html < Slidev::Content
        NEEDED = /#{TAG}|^[^\n]*\S[^\n]*<!--|^[ \t]+<!--|-->[ \t]*\S/
        WRAPPER = /<div\b[^>]*(?:col|grid|split|flex)[^>]*>/i

        def self.convert(text) = NEEDED.match?(text) ? new(text).markdown : text

        # Turns a slide that ends with a row of two div elements into the slots of the columns layout. Returns nil for all others.
        def self.columns(text)
          marks = text.to_enum(:scan, /#{FENCE}|`[^`\n]*`|<!--.*?-->|<\/?div\b[^>]*>/mi).map { Regexp.last_match || raise }.select { |mark| mark[0].to_s.match?(/\A<\/?div/i) }
          start = marks.index { |mark| WRAPPER.match?(mark[0].to_s) }
          return unless start

          depth = 0
          edges = [] #: Array[MatchData]
          marks.drop(start).each do |mark|
            opening = !mark[0].to_s.start_with?("</")
            depth += opening ? 1 : -1
            edges << mark if depth == (opening ? 2 : 1) || depth.zero? || edges.empty?
            break if depth.zero?
          end
          return unless edges.size == 6 && depth.zero?

          before, *inside, after = [0, *edges.flat_map { |mark| [mark.begin(0), mark.end(0)] }, text.size].each_slice(2).map { |from, to| text[from.to_i...to].to_s }
          return unless [inside[0], inside[2], inside[4], after.to_s.gsub(COMMENT, "")].join.strip.empty?

          title, rest = before.to_s.gsub(COMMENT, "").strip.then { |part| part.match?(Slidev::HEADING) ? part.split("\n", 2) : [nil, part] }
          slots = { "left" => [rest, inside[1]].join("\n\n"), "right" => inside[3].to_s }.transform_values { |part| convert(part.strip) }
          [title, *slots.reject { |_, part| part.empty? }.map { |name, part| Marp.group(name, part) }, *"#{before}#{after}".scan(/<!--.*?-->/m)].compact.join("\n\n")
        end

        def initialize(text)
          @comments = [] #: Array[String]
          super(text, "", "")
        end

        def markdown = [steps.last, *@comments, note].reject { |part| part.to_s.empty? }.join("\n\n").encode("UTF-8")

        def resolve(path) = path

        private

        def scale = 1

        def math(token) = @text << token

        def import(token) = @text << token

        def fence(token) = @text << token.gsub(/^[ \t]+/) { |space| space[@indent..].to_s }

        # Speaker notes work anywhere in Marp, and in a paragraph of their own in Suada.
        def comment(token, scanner)
          return @text << token if @text.match?(/(?:\A|\n)\z/) && scanner.check(/[ \t]*(?:\n|\z)/)

          @comments << token if token.match?(/\w/)
        end
      end
    end
  end
end
