# frozen_string_literal: true

require "uri"
require_relative "../attributes"
require_relative "../data_table"

module Suada
  class Parser
    module CodeAttributes
      OPTIONS = { title: :string, src: :string, range: :string, region: :key, dedent: :flag, cite: :string, compare: %w[before after],
                  glyphs: :flag, k: :key, from: :key, flow: :flag, wipe: :string,
                  focus: :string, lines: :flag, diff: :flag, out: %w[fade sink none], in: %w[fade rise draw none], delay: 0..5000 }.freeze
      # Slidev writes {1|2-3} and reveal.js writes [1|2-3].
      LINE_STEPS = /\A[^\s{}\[]*\s*[\[{]((?:all|\*|\d[\d,-]*)(?:\|(?:all|\*|\d[\d,-]*))*)[\]}]/

      def self.parse(raw, path, line, fences = [])
        info = raw.sub(/\A {0,3}(?:\x60{3,}|~{3,})[ \t]*/, "").strip
        ranges = info[LINE_STEPS, 1].to_s
        if ranges.match?(/\d/)
          raise BuildError.new(kind: :parse, file: path, line:, message: "line numbers need an attribute name", help: "write {focus=#{ranges.gsub('*', 'all')}}")
        end

        match = /\A([^\s{}]+)?\s*(?:\{(.*)\})?\z/.match(info)
        error(path, line, "unsupported code fence options") unless match
        language, body = match.captures
        return [language, {}] unless body

        allowed = OPTIONS.dup
        if language && fences.include?(language)
          allowed[:alt] = :string
          allowed.merge!(run: :flag, recorded: :string) if language == "ruby"
        end
        allowed.default_proc = ->(_, key) { :string if /\Amark-[a-z0-9-]+\z/.match?(key) }
        attrs = Attributes.parse(body, allowed:, file: path, line:)
        if DataTable::SEPARATORS.key?(language) && !fences.include?(language)
          unless attrs[:src] && (attrs.keys - %i[src range region]).empty?
            raise BuildError.new(kind: :parse, file: path, line:, message: "#{language} accepts only src, with range or region",
                                 help: "remove the other attributes, or omit the language to show the text as code")
          end
          attrs = { range: "all", **attrs } unless attrs[:region]
        end
        if attrs.keys.intersect?(%i[src range region dedent cite]) &&
           (!attrs[:src] || attrs.slice(:range, :region).size != 1 || fences.include?(language))
          raise BuildError.new(kind: :parse, code: "SU0220", file: path, line:, message: "invalid source excerpt",
                               help: "use src with either range or region on a regular code fence, without run")
        end
        if attrs[:focus]&.include?("|") && attrs[:focus].split("|", -1).any?(&:empty?)
          raise BuildError.new(kind: :parse, file: path, line:, message: "invalid focus range ''", help: "write lines on both sides of |, such as focus=1|2-3|all")
        end
        error(path, line, "recorded needs the run attribute") if attrs[:recorded] && !attrs[:run]
        if (cite = attrs[:cite])
          begin
            url = URI.parse(cite)
            error(path, line, "cite must be a public HTTPS URL") unless url.is_a?(URI::HTTPS) && url.host && !url.userinfo
          rescue URI::InvalidURIError
            error(path, line, "invalid cite URL")
          end
        end
        error(path, line, "compare needs a regular code fence without diff") if attrs[:compare] && (attrs[:diff] || fences.include?(language))
        required = attrs.keys.find { |name| name.to_s.start_with?("mark-") || %i[from flow].include?(name) }
        if required && !attrs[:glyphs]
          raise BuildError.new(kind: :motion, file: path, line:, message: "#{required} needs the glyphs attribute",
                               help: "add glyphs to the code fence or remove #{required}")
        end
        attrs.fetch(:wipe, "").split.each do |tone|
          next if attrs.key?(:"mark-#{tone}")

          raise BuildError.new(kind: :motion, file: path, line:, message: "wipe needs a mark-#{tone} attribute",
                               help: "add mark-#{tone} to the code fence or remove the tone from wipe")
        end
        [language, attrs]
      end

      def self.error(path, line, message)
        raise BuildError.new(kind: :parse, file: path, line:, message:,
                             help: 'write a language and optional attributes in braces, such as ruby {title="app.rb" focus=2-3}')
      end
      private_class_method :error
    end
  end
end
