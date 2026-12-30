# frozen_string_literal: true

require "psych"

module Suada
  class Edition
    Selection = Data.define(:name, :purpose, :routes, :keyframes, :files, :configured)
    def selection = Selection.new(name, purpose, routes.freeze, keyframes.freeze, files.freeze, configured?)

    NO_NOTES = [] #: Array[Parser::Note]
    NO_NOTES.freeze
    EMPTY = {} #: Hash[String, untyped]
    EMPTY.freeze
    NAME = /\A[a-z][a-z0-9-]*\z/
    HELP = "check suada.yml and list explicit, non-draft slide keys in source order"
    LIST = "write chapters: on one line and each path below it, as in - intro.md"
    YAML_HELP = "indent with spaces instead of tabs, and check the colons, brackets and quotes near this line"
    attr_reader :path, :name, :options, :files, :inputs

    def initialize(root, name, unsaved)
      @root, @name, @unsaved = root, name, unsaved
      @path = File.join(root, "suada.yml")
      @files = {}
      @lines = {}
      @inputs = [@path]
      config = configuration
      @chapters = config.fetch("chapters", [])
      invalid("chapters must be a list", "chapters", help: LIST) unless @chapters.is_a?(Array)
      editions = config.fetch("editions", EMPTY) #: Hash[String, untyped]
      invalid("editions must be a mapping") unless editions.is_a?(Hash)
      @configured = !editions.empty?
      @options = name ? editions[name] : {}
      return unless name

      invalid("unknown edition '#{name}'", help: editions.empty? ? "add it under editions in suada.yml" : Hint.near(name, editions.keys.map(&:to_s), "use one of: #{editions.keys.join(', ')}")) unless @options.is_a?(Hash) && NAME.match?(name)
      check_fields(@options, %w[purpose include css routes keyframes replace])
      invalid("purpose must be stage or public", "purpose") unless %w[stage public].include?(@options["purpose"])
    end

    def configured? = @configured
    def purpose = options["purpose"]
    def routes = options.fetch("routes", EMPTY)
    def keyframes = options.fetch("keyframes", EMPTY)

    def chapters
      @sources ||= @chapters.map { |name| read_chapter(name) }
    end

    def select(parsed, parser)
      return parsed unless name

      slides = parsed.slides
      indexes = slides.each_with_index.to_h { |slide, i| [slide.settings[:key], i] }
      keys = options["include"]
      check_order(keys, indexes, "include")
      positions = keys.map { |key| indexes.fetch(key) }
      replacements = options.fetch("replace", EMPTY) #: Hash[String, String]
      invalid("replace must map included keys to Markdown files", "replace") unless replacements.is_a?(Hash) && (replacements.keys - keys).empty?
      settings = parsed.settings.dup
      slides = slides.dup unless replacements.empty?
      selected = positions.each_with_index.map do |position, i|
        slide = slides.fetch(position)
        if replacements.key?(slide.key)
          chapter = read_chapter(replacements.fetch(slide.key))
          replacement = parser.chapter(chapter)
          invalid("replacement must contain only slide '#{slide.key}'", "replace") unless replacement.one? && replacement.first.settings[:key] == slide.key && !replacement.first.settings[:draft]
          files[slide.key] = chapter.path
          slide = slides[position] = replacement.first.with(number: slide.number)
        end
        if position != (i.zero? ? 0 : positions.fetch(i - 1) + 1)
          slide = slide.with(settings: slide.settings.merge(transition: "cut"))
        end
        purpose == "public" && !slide.speaker_notes.empty? ? slide.with(speaker_notes: NO_NOTES) : slide
      end
      check_routes(keys)
      check_frames(selected)
      unless replacements.empty?
        settings.delete(:time)
        parser.sections(slides, settings)
      end
      if options.key?("css")
        invalid("css must be a path", "css") unless options["css"].is_a?(String) && !options["css"].empty?
        settings[:css] = options["css"]
      end
      if positions.size != slides.size
        settings.delete(:time)
        settings[:sections] = settings.fetch(:sections, []).filter_map do |section|
          range = section["start"]..section["end"]
          kept = positions.each_index.select { |i| range.cover?(positions[i]) }
          next if kept.empty? || (purpose == "public" && !positions.include?(range.begin))
          section.merge("start" => kept.first, "end" => kept.last, "plannedMs" => kept.size == range.size ? section["plannedMs"] : 0)
        end
      end
      parsed.with(slides: selected, settings:, moved: {})
    end

    private

    def configuration
      return {} unless @unsaved.key?(path) || File.file?(path)
      text = @unsaved.fetch(path) { AssetResolver.read(path) }
      stream = Psych.parse_stream(text)
      invalid("expected a single YAML document") if stream.children.size > 1
      document = stream.children.first
      root = document.root if document.is_a?(Psych::Nodes::Document)
      locate(root, []) if root
      config = Psych.safe_load(text, freeze: true)
      invalid("suada.yml must be a mapping", help: LIST) unless config.is_a?(Hash)
      check_fields(config, %w[lint chapters editions])
      config
    rescue Psych::SyntaxError => e
      invalid("invalid YAML: #{e.problem}", "editions", e.line, help: YAML_HELP)
    rescue Psych::Exception => e
      invalid("invalid YAML: #{e.message}", "editions", 1)
    end

    def locate(node, scope)
      return unless node.is_a?(Psych::Nodes::Mapping)
      seen = Set.new
      node.children.each_slice(2) do |k, v|
        invalid("expected a string key") unless k.is_a?(Psych::Nodes::Scalar)
        key = k.value
        line = k.start_line.to_i + 1
        invalid("duplicate setting '#{key}'", key, line) unless seen.add?(key)
        @lines[key] = line if scope.empty? || scope == ["editions"] || scope[1] == name
        locate(v || raise, [*scope, key])
      end
    end

    def check_fields(mapping, allowed)
      (mapping.keys - allowed).each { |key| invalid("unknown setting '#{key}'", key, help: Hint.near(key.to_s, allowed, "use one of: #{allowed.join(', ')}")) }
    end

    def read_chapter(name)
      invalid("expected a relative chapter path", "chapters", help: LIST) unless name.is_a?(String) && !name.start_with?("/") && !name.include?("\0")
      file = File.absolute_path(name, @root)
      real = File.exist?(file) ? File.realpath(file) : File.join(File.realpath(File.dirname(file)), File.basename(file))
      unless real.start_with?(File.join(File.realpath(@root), "")) && (@unsaved.key?(file) || File.file?(file))
        invalid("chapter must be a file inside the deck: #{name}", "chapters", help: "write the path from the folder of suada.yml")
      end
      inputs << file
      source = @unsaved.key?(file) ? Source.from_text(file, @unsaved.fetch(file)) : Source.read(file)
      invalid("remove frontmatter from #{name}", "chapters", help: "keep the settings in the main Markdown file") if source.lines.first&.chomp == "---"
      source
    rescue SystemCallError => e
      invalid(e.message, "chapters")
    end

    def check_order(keys, indexes, field)
      invalid("#{field} requires a nonempty list of explicit keys", field) unless keys.is_a?(Array) && !keys.empty?
      previous = -1
      keys.each do |key|
        index = indexes[key]
        invalid("unknown, implicit or draft slide '#{key}'", field, help: Hint.near(key.to_s, indexes.keys.compact, HELP)) unless key.is_a?(String) && index
        invalid("duplicate or out-of-order slide '#{key}'", field) unless index > previous
        previous = index
      end
    end

    def check_routes(keys)
      return unless options.key?("routes")
      invalid("only stage editions can specify routes", "routes") unless purpose == "stage"
      invalid("routes must define main", "routes") unless routes.is_a?(Hash) && routes.key?("main")
      main = routes["main"]
      invalid("main must define slides", "main") unless main.is_a?(Hash)
      check_order(main["slides"], keys.each_with_index.to_h, "main")
      routes.each do |id, route|
        invalid("invalid route '#{id}'", id) unless id.is_a?(String) && NAME.match?(id) && route.is_a?(Hash)
        check_fields(route, %w[slides budget])
        slides = route["slides"]
        check_order(slides, main["slides"].each_with_index.to_h, id)
        invalid("route '#{id}' must keep the conclusion", id) unless slides.last == main["slides"].last
        next unless route.key?("budget")
        budget = route["budget"]
        unless budget.is_a?(Hash) && budget.keys.sort_by(&:to_s) == slides.sort && budget.values.all? { |v| PlannedTime.parse(v).to_i.positive? }
          invalid("budget needs a positive duration for every slide on '#{id}'", id)
        end
      end
    end

    def check_frames(slides)
      invalid("keyframes must be a mapping", "keyframes") unless keyframes.is_a?(Hash)
      keyframes.each do |key, numbers|
        slide = slides.find { |s| s.key == key }
        unless slide && numbers.is_a?(Array) && numbers.all? { |n| n.is_a?(Integer) && n.between?(1, slide.steps.size) }
          invalid("invalid keyframes for '#{key}'", "keyframes")
        end
      end
    end

    def invalid(message, field = "editions", line = nil, help: HELP)
      raise BuildError.new(kind: :parse, code: "SU0240", message:, file: path, line: line || @lines[field] || @lines[name] || 1, help:)
    end
  end
end
