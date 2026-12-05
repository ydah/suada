# frozen_string_literal: true

require "psych"
require_relative "browser_output"

module Suada
  module Lint
    RULES = {
      "overflow" => ["SU0801", "error", "keep content within the canvas"],
      "min-font-size" => ["SU0802", "warning", "increase text to at least 24px at 1280px canvas width"],
      "contrast" => ["SU0803", "warning", "increase text contrast to at least 4.5:1"],
      "missing-alt" => ["SU0804", "warning", "add a description to the image's Markdown alt text"],
      "word-count" => ["SU0805", "warning", "put details into notes or divide the step"],
      "font-not-loaded" => ["SU0806", "warning", "install the font or include it with the theme"],
      "unused-layout" => ["SU0807", "warning", "remove the unused layout or select it on a slide"],
      "heavy-motion" => ["SU0808", "warning", "split up the animated text"]
    }.freeze

    def self.run(deck, path)
      severities = configuration(path)
      script = File.read(File.join(__dir__ || raise, "assets", "lint.js"))
      rows = BrowserOutput.with_page(deck, path, "all") do |page, width, _height|
        page.evaluate("const width = #{width};\n#{script}")
      end #: Array[row]
      used = deck.slides.flat_map { |slide| slide.steps.map(&:layout) }.uniq
      deck.layouts.each do |layout|
        next if used.include?(layout.name)

        rows << { "rule" => "unused-layout", "message" => "layout '#{layout.name}' is not used", "file" => layout.file }
      end
      rows.filter_map do |row|
        rule = row.fetch("rule")
        code, default, help = RULES.fetch(rule)
        severity = severities.fetch(rule, default)
        next if severity == "off"

        BuildError.new(kind: :lint, code:, severity:, message: row.fetch("message"), help:,
                       file: row["file"] || deck.path, line: row["line"], slide_number: row["slide"],
                       slide_key: row["key"], step_number: row["step"])
      end
    end

    def self.configuration(path)
      config = File.join(File.dirname(File.expand_path(path)), "suada.yml")
      result = {} #: Hash[String, String]
      return result unless File.file?(config)

      document = Psych.safe_load(File.read(config)) #: Object
      raise UsageError, "suada.yml must contain a mapping" unless document.is_a?(Hash)

      values = document.fetch("lint", result)
      raise UsageError, "suada.yml lint must contain a mapping" unless values.is_a?(Hash)

      values.each do |name, severity|
        unless name.is_a?(String) && RULES.key?(name) && severity.is_a?(String) && %w[error warning off].include?(severity)
          raise UsageError, "invalid lint rule or severity in suada.yml: #{name}"
        end

        result[name] = severity
      end
      result
    rescue Psych::Exception => e
      raise UsageError, "invalid suada.yml: #{e.message}"
    end
    private_class_method :configuration
  end
end
