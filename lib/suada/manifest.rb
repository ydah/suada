# frozen_string_literal: true

require "json"
require "cgi/escape"
require "commonmarker"
require "nokogiri"

module Suada
  module Manifest
    PRIVATE_NOTES_MARKER = "SUADA_PRIVATE_SPEAKER_NOTES"

    def self.for(deck, version: 2)
      raise UsageError, "manifest version must be 2 or 3" unless [2, 3].include?(version)

      settings = deck.settings
      ratio = settings.fetch(:aspect_ratio, "16:9")
      width, height = settings.fetch(:canvas) { Frontmatter::CANVASES.fetch(ratio) }
      if settings.key?(:canvas)
        divisor = width.gcd(height)
        ratio = "#{width / divisor}:#{height / divisor}"
      end
      slides = deck.slides.each_with_index.map do |slide, index|
        { index: index, key: slide.key, src: format("slides/%03d-%s.html", index, slide.key),
          steps: slide.steps.length, transition: slide.steps.first.transition,
          hasNotes: !slide.notes.empty?, skip: slide.settings.fetch(:skip, false) }
      end
      manifest = { version:, generator: "suada", generatorVersion: VERSION, title: deck.title,
        lang: settings.fetch(:lang, "en"), slideCount: slides.size, aspectRatio: ratio,
        canvasWidth: width, canvasHeight: height, plannedDurationMs: settings[:time],
        sections: settings.fetch(:sections, []), slides: slides } #: manifest
      manifest.delete(:plannedDurationMs) if settings[:time].nil?
      if version == 3
        model = Model.from_rendered(deck)
        manifest[:plans] = model.slides.to_h { |slide| [slide.key, slide.steps.map { |step| step.plan.to_h }] }
        manifest[:notesVersion] = settings[:notes] == "step" ? 2 : 1
      end
      manifest[:plugins] = deck.plugins.runtime_entries if version == 3 || !deck.plugins.runtime_entries.empty?
      manifest
    end

    def self.notes_json(deck)
      slides = deck.slides.reject { |slide| slide.speaker_notes.empty? }
      if deck.settings[:notes] == "step"
        notes = slides.to_h do |slide|
          by_step = slide.speaker_notes.group_by(&:step)
          slide_notes = note_markup(by_step.delete(1) || [])
          [slide.key, { slide: slide_notes, steps: by_step.transform_values { |group| note_markup(group) } }]
        end
        return JSON.pretty_generate({ version: 2, notes: notes }) + "\n"
      end

      legacy = slides.to_h { |slide| [slide.key, slide.notes] }
      payload = { version: 1, notes: legacy } #: { version: Integer, notes: Hash[String, String], ?warning: String }
      if !deck.settings.dig(:lines, :notes) && slides.any? { |slide| slide.speaker_notes.any? { |note| note.step > 1 } }
        payload[:warning] = "Notes after a step separator appear on every step. Set notes: step to show them on their steps, or notes: legacy to keep this behavior."
      end
      JSON.pretty_generate(payload) + "\n"
    end

    def self.note_markup(notes)
      return "" if notes.empty?

      options = { render: { unsafe: false, hardbreaks: true, github_pre_lang: true, escaped_char_spans: true },
                  extension: { header_ids: nil, table: true, autolink: true, strikethrough: true, tasklist: true, shortcodes: true } } #: Commonmarker::options
      markdown = notes.map(&:text).join("\n\n")
      html = Commonmarker.parse(markdown, options: options).to_html(options: options, plugins: { syntax_highlighter: nil })
      fragment = Nokogiri::HTML5.fragment(html)
      fragment.css("img").each { |image| image.replace(CGI.escapeHTML(image["alt"].to_s)) }
      fragment.css("a[href]").each do |link|
        href = link["href"].to_s
        scheme = href[/\A[a-z][a-z\d+.-]*:/i]&.downcase
        if href.empty? || href.match?(/[[:cntrl:]\s]/) || (scheme && !%w[http: https: mailto:].include?(scheme))
          link.remove_attribute("href")
        else
          link["target"] = "_blank"
          link["rel"] = "noopener noreferrer"
        end
      end
      fragment.to_html
    end
  end
end
