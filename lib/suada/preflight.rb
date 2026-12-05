# frozen_string_literal: true

require_relative "lint"

module Suada
  module Preflight
    RESOURCE = %r{\A(?:[a-z][a-z\d+.-]*:|//)}i
    CSS_RESOURCE = /(?:url\s*\(\s*|@import\s+)["']?([^\s"'\)]+)/i

    def self.run(deck, path, screen: nil)
      canvas = Manifest.for(deck)
      width = canvas.fetch(:canvasWidth)
      height = canvas.fetch(:canvasHeight)
      findings = [] #: Array[BuildError]
      if screen
        target = /\A([1-9][0-9]*)x([1-9][0-9]*)\z/.match(screen)
        raise UsageError, "screen size must look like 1920x1080" unless target

        if target[1].to_i < width || target[2].to_i < height
          findings << finding(deck, "SU0810", "warning", "canvas #{width}x#{height} exceeds screen #{screen}",
                              "use a smaller canvas or check that the venue display can scale it")
        end
      end

      paths = deck.css.scan(CSS_RESOURCE).flatten
      deck.slides.each do |slide|
        document = Nokogiri::HTML5.fragment(slide.html)
        document.css("[src], [poster], object[data], link[href], [srcset]").each do |node|
          %w[src poster].each { |key| paths << node[key].to_s }
          paths << node["data"].to_s if node.name == "object"
          paths << node["href"].to_s if node.name == "link"
          node["srcset"].to_s.split(",").each { |entry| paths << entry.split.first.to_s }
        end
      end
      external = paths.any? { |url| RESOURCE.match?(url) && !url.downcase.start_with?("data:") }
      if external
        findings << finding(deck, "SU0811", "error", "deck contains an external resource",
                            "bundle the resource locally so the deck works offline")
      else
        findings.concat(Lint.run(deck, path))
      end
      if deck.slides.all? { |slide| slide.speaker_notes.empty? }
        findings << finding(deck, "SU0812", "warning", "deck has no speaker notes",
                            "add a standalone Markdown comment wherever the presenter needs a reminder")
      end
      findings
    end

    def self.finding(deck, code, severity, message, help)
      BuildError.new(kind: :lint, code:, severity:, message:, help:, file: deck.path)
    end
    private_class_method :finding
  end
end
