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

    # Yields each link to a missing slide or step. Without an edition, a missing slide is only a lint warning.
    # A link to a slide that has only its number as a key is also a warning, because another slide can take the number.
    def self.broken_links(deck)
      sizes = deck.slides.to_h { |s| [s.key, s.steps.size] }
      numbered = deck.slides.filter_map { |s| s.key if s.key.match?(/\Aslide-\d+\z/) && !s.settings[:key] && !s.title.match?(/[a-z\d]/i) }
      deck.slides.each do |slide|
        next unless slide.include?('href="#')
        slide.steps.each do |step|
          Nokogiri::HTML5.fragment(step.html).css("a[href]").each do |link|
            next if link.key?("data-section") || link.key?("data-footnote-ref") || link.key?("data-footnote-backref")
            href = URI::RFC2396_PARSER.unescape(link["href"].to_s).scrub
            match = %r{\A#([^/]+)(?:/(\d+|@[^/]*))?\z}.match(href)
            next unless match
            key, dest = match[1].to_s, match[2] || "1"
            number = dest.start_with?("@") ? deck.step_names.dig(key, dest.delete_prefix("@")) : dest.to_i
            found = number && number.between?(1, sizes.fetch(key, 0))
            next if found && !numbered.include?(key)

            help = "link to a slide and step included in this #{deck.edition ? 'edition' : 'deck'}"
            help = missing_slide(deck, key, help) unless sizes.key?(key)
            help = %(add "key" to the settings of that slide, such as <!-- {"key":"plan"} -->, and link to #plan) if found
            rows = deck.origins.select { |r| r["position"]["key"] == slide.key && r["position"]["step"] == step.number }
            path = [link, *link.ancestors]
            depth = path.index { |node| node["class"].to_s.match?(/\bslot-/) }.to_i
            slot = path[depth]["class"].to_s[/\bslot-(\S+)/, 1]
            ordinal = path[depth].element_children.find_index(path[depth - 1]) if depth.positive?
            row = rows.find { |r| r["position"].values_at("slot", "ordinal") == [slot, ordinal] } || rows.first
            yield BuildError.new(kind: :parse, code: found ? "SU0820" : "SU0221", file: deck.files.fetch(slide.key, deck.path),
                                 line: row&.dig("declaredAt", "line"), slide_key: slide.key, step_number: step.number,
                                 message: found ? "##{key} names another slide after you add, remove or move slides" : "unknown destination #{href}",
                                 help:, severity: !found && (deck.edition || match[2]) ? "error" : "warning")
          end
        end
      end
    end

    # A numbered key names another slide after a reorder, so a link by title needs a key of its own.
    def self.missing_slide(deck, key, help)
      slide = deck.slides.find { |item| item.title.tr(" ", "-") == key.tr(" ", "-") }
      return Hint.near(key, deck.slides.map(&:key), help) unless slide&.key.to_s.match?(/\Aslide-\d+\z/)

      %(links use the slide key, not its title; add "key" to the settings of that slide, such as <!-- {"key":"plan"} -->, and link to #plan)
    end
    private_class_method :missing_slide

    def validate_links(deck)
      CompilationContext.broken_links(deck) { |error| raise error if error.severity == "error" }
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
      raise BuildError.new(kind: :source, file: @source.path, message: Hint.system(e), help: "check dependencies and rebuild")
    end
  end
end
