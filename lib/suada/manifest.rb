# frozen_string_literal: true

require "json"

module Suada
  module Manifest
    def self.for(deck)
      settings = deck.settings
      ratio = settings.fetch(:aspect_ratio, "16:9")
      slides = deck.slides.each_with_index.map do |slide, index|
        { index: index, key: slide.key, src: format("slides/%03d-%s.html", index, slide.key),
          steps: slide.steps.length, transition: slide.steps.first.transition,
          hasNotes: !slide.notes.empty?, skip: slide.settings.fetch(:skip, false) }
      end
      manifest = { version: 2, generator: "suada", generatorVersion: VERSION, title: deck.slides.first&.title.to_s,
        lang: settings.fetch(:lang, "en"), slideCount: slides.size, aspectRatio: ratio,
        canvasWidth: ratio == "4:3" ? 960 : 1280, canvasHeight: 720, plannedDurationMs: settings[:time],
        sections: settings.fetch(:sections, []), slides: slides } #: manifest
      manifest.delete(:plannedDurationMs) if settings[:time].nil?
      manifest
    end

    def self.notes_json(deck)
      notes = deck.slides.reject { |slide| slide.notes.empty? }.to_h { |slide| [slide.key, slide.notes] }
      JSON.pretty_generate({ version: 1, notes: notes }) + "\n"
    end
  end
end
