# frozen_string_literal: true

require_relative "lint"
require_relative "offline"

module Suada
  module Preflight
    RESOURCE = %r{\A(?:[a-z][a-z\d+.-]*:|//)}i
    CSS_RESOURCE = /(?:url\s*\(\s*|@import\s+)["']?([^\s"'\)]+)/i

    def self.projection(width, height, screen, reserve_bottom = 0)
      match = /\A([1-9][0-9]*)x([1-9][0-9]*)\z/.match(screen || "#{width}x#{height}")
      raise UsageError, "screen size must look like 1920x1080" unless match

      w, h = match[1].to_i, match[2].to_i
      raise UsageError, "reserve-bottom must fit the screen" unless reserve_bottom.between?(0, h)

      scale = [w.fdiv(width), h.fdiv(height)].min
      y = (h - (height * scale)) / 2
      { width: w, height: h, scale:, offsetX: (w - (width * scale)) / 2, offsetY: y,
        reservedBottom: ((reserve_bottom - y) / scale).clamp(0.0, height.to_f) }
    end

    def self.run(deck, path, screen: nil, visual: nil, offline: false, reserve_bottom: 0)
      canvas = Manifest.for(deck)
      width = canvas.fetch(:canvasWidth)
      height = canvas.fetch(:canvasHeight)
      projection = projection(width, height, screen, reserve_bottom)
      if visual && (File.symlink?(visual) || [path, *deck.inputs].any? { |input| File.identical?(input, visual) })
        raise UsageError, "choose a separate output file for the visual report"
      end
      measurements = [] #: Array[Lint::row]
      visits = [] #: Array[Offline::visit]
      findings = [] #: Array[BuildError]
      if projection[:scale] < 1
        findings << finding(deck, "SU0810", "warning", "canvas #{width}x#{height} exceeds screen #{screen}",
                            "use a smaller canvas or check that the venue display can scale it")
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
      elsif offline
        visits = Offline.walk(deck, width, height)
        visits.each do |row|
          next if row["status"] == "pass"

          findings << BuildError.new(kind: :lint, file: deck.path, code: "SU0813",
                                     slide_key: row["key"], step_number: row["step"], slide_number: row["slide"],
                                     message: "#{row['format']} offline: #{row['errors'].join(', ')}",
                                     help: "bundle a readable local resource and rebuild both distributions")
        end
      end
      if findings.none? { |issue| issue.severity == "error" }
        findings.concat(Lint.run(deck, path, projection:, measurements: visual ? measurements : nil))
      end
      if visual
        report = { version: "suada.visual/1", canvas: { width:, height: }, projection:, measurements:, offline: visits }
        BrowserOutput.save_file(visual) { |file| File.write(file, JSON.pretty_generate(report) + "\n") }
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
