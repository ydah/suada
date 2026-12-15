# frozen_string_literal: true

require_relative "edition"
require_relative "source_resolver"

module Suada
  class CompilationContext
    attr_reader :edition, :resolver

    def initialize(source, name, unsaved, cache)
      @source = source
      @unsaved = unsaved
      @edition = Edition.new(source.dir, name, unsaved)
      @resolver = SourceResolver.new(source.dir, edition.files, unsaved, cache)
    end

    def inputs = edition.inputs + resolver.inputs

    def step_names(slides)
      names = {} #: Hash[String, Hash[String, Integer]]
      slides.each do |slide|
        steps = {} #: Hash[String, Integer]
        steps[slide.settings[:first_step]] = 1 if slide.settings[:first_step]
        slide.steps.each { |step| steps[step.attrs[:name]] = step.number if step.attrs[:name] }
        names[slide.key] = steps.freeze unless steps.empty?
      end
      names.freeze
    end

    def validate_links(deck)
      sizes = deck.slides.to_h { |s| [s.key, s.steps.size] }
      deck.slides.each do |slide|
        next unless slide.html.include?('href="#')
        slide.steps.each do |step|
          Nokogiri::HTML5.fragment(step.html).css("a[href]").each do |link|
            next if link.key?("data-footnote-ref") || link.key?("data-footnote-backref")
            match = %r{\A#([a-z0-9-]+)(?:/(\d+|@[^/]*))?\z}.match(link["href"].to_s)
            next unless match
            next unless match[2] || deck.edition
            key, dest = match[1].to_s, match[2] || "1"
            number = dest.start_with?("@") ? deck.step_names.dig(key, dest.delete_prefix("@")) : dest.to_i
            next if number && number.between?(1, sizes.fetch(key, 0))

            row = deck.origins.find { |r| r["position"]["key"] == slide.key && r["position"]["step"] == step.number }
            raise BuildError.new(kind: :parse, code: "SU0221", file: deck.files.fetch(slide.key, deck.path),
                                 line: row&.dig("declaredAt", "line"), slide_key: slide.key, step_number: step.number,
                                 message: "unknown destination #{link['href']}", help: "link to a slide and step included in this edition")
          end
        end
      end
    end

    def input_digest(paths, stylesheets, versions)
      root = Pathname(@source.dir)
      files = paths.filter_map do |file|
        bytes = if file == @source.path
                  @source.text
                elsif @unsaved.key?(file)
                  @unsaved.fetch(file)
                elsif stylesheets.key?(file)
                  stylesheets.fetch(file)
                elsif File.file?(file)
                  File.binread(file)
                end
        next unless bytes
        [Pathname(file).relative_path_from(root).to_s, Digest::SHA256.hexdigest(bytes)]
      end
      Digest::SHA256.hexdigest(JSON.generate(["suada.input/1", VERSION, edition.name, versions.sort, files.sort]))
    rescue SystemCallError => e
      raise BuildError.new(kind: :source, file: @source.path, message: e.message, help: "check dependencies and rebuild")
    end
  end
end
