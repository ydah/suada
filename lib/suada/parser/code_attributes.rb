# frozen_string_literal: true

require_relative "../attributes"

module Suada
  class Parser
    module CodeAttributes
      OPTIONS = { glyphs: :flag, k: :key, from: :key, flow: :flag, wipe: :string,
                  focus: :string, lines: :flag, diff: :flag, out: %w[fade sink none], in: %w[fade rise draw none], delay: 0..5000 }.freeze

      def self.parse(raw, path, line, fences = [])
        info = raw.sub(/\A {0,3}(?:\x60{3,}|~{3,})[ \t]*/, "").strip
        match = /\A([^\s{}]+)?\s*(?:\{(.*)\})?\z/.match(info)
        error(path, line, "unsupported code fence options") unless match
        language, body = match.captures
        return [language, {}] unless body

        allowed = OPTIONS.dup
        if language && fences.include?(language)
          allowed[:alt] = :string
          allowed[:run] = :flag if language == "ruby"
        end
        allowed.default_proc = ->(_, key) { :string if /\Amark-[a-z0-9-]+\z/.match?(key) }
        attrs = Attributes.parse(body, allowed:, file: path, line:)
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
        raise BuildError.new(kind: :parse, file: path, line:, message:, help: "write a language and optional code attributes after the opening fence")
      end
      private_class_method :error
    end
  end
end
