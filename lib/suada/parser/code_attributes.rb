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
      DIAGRAM_OPTIONS = { k: :key, active: :string }.freeze
      DATA_OPTIONS = { src: :string, range: :string, region: :key, columns: :string }.freeze
      # Slidev writes {1|2-3} and reveal.js writes [1|2-3].
      LINE_STEPS = /\A[^\s{}\[]*\s*[\[{]((?:all|\*|\d[\d,-]*)(?:\|(?:all|\*|\d[\d,-]*))*)[\]}]/

      def self.parse(raw, path, line, fences = [])
        info = raw.sub(/\A {0,3}(?:\x60{3,}|~{3,})[ \t]*/, "").strip
        ranges = info[LINE_STEPS, 1].to_s
        if ranges.match?(/\d/)
          raise BuildError.new(kind: :parse, file: path, line:, message: "line numbers need an attribute name", help: "write {focus=#{ranges.gsub('*', 'all')}}")
        end

        # Zenn writes diff before the language.
        if (match = /\Adiff\s+([\w+#.-]+)(?::([^\s"{}]+))?\z/.match(info))
          options = match[2] ? "diff title=\"#{match[2]}\"" : "diff"
          raise BuildError.new(kind: :parse, file: path, line:, message: "unsupported code fence options", help: "write #{match[1]} {#{options}}")
        end
        match = /\A([^\s{}]+)?\s*(?:\{(.*)\})?\z/.match(info)
        error(path, line, "unsupported code fence options") unless match
        language, body = match.captures
        language, name = named(language, fences)
        return [language, name ? { title: name } : {}] unless body

        data = DataTable::SEPARATORS.key?(language) && !fences.include?(language)
        diagram = language == "mermaid" && !fences.include?(language)
        allowed = (if data then DATA_OPTIONS else diagram ? DIAGRAM_OPTIONS : OPTIONS end).dup
        if language && fences.include?(language)
          allowed[:alt] = :string
          allowed.merge!(run: :flag, recorded: :string) if language == "ruby"
        end
        allowed.default_proc = ->(_, key) { :string if /\Amark-[a-z0-9-]+\z/.match?(key) }
        attrs = Attributes.parse(body, allowed:, file: path, line:)
        attrs = { title: name, **attrs } if name
        attrs = { range: "all", **attrs } if data && attrs[:src] && !attrs[:region]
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

      # Qiita and Zenn write the name of the file after the language, as in ruby:app.rb.
      def self.named(language, fences)
        kind, name = language&.match(/\A([\w+#.-]+):([^:]+)\z/)&.captures
        kind && name && !DataTable::SEPARATORS.key?(kind) && !fences.include?(kind) ? [kind, name] : [language, nil]
      end

      def self.error(path, line, message)
        raise BuildError.new(kind: :parse, file: path, line:, message:,
                             help: 'write a language and optional attributes in braces, such as ruby {title="app.rb" focus=2-3}')
      end
      private_class_method :error, :named
    end
  end
end
