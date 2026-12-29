# frozen_string_literal: true

module Suada
  class LSP
    class Deck < Document
      SETTINGS = { "theme" => AssetResolver::OFFICIAL, "aspect_ratio" => Frontmatter::CANVASES.keys, "transition" => Attributes::TRANSITIONS,
                   "dispatch" => %w[strict ranked], "notes" => %w[legacy step], "breaks" => %w[true false], "page_numbers" => %w[true false total], "progress" => %w[true false] }.freeze
      attr_reader :errors

      def initialize(uri, text, version)
        super
        @slides = []
        @titles = {}
        @step_names = {}
        @session = Pipeline::Session.new(path, preview: true)
      end

      def compile(stylesheets = {}, unsaved = {})
        @rendered = nil
        @errors = []
        @edition_files = []
        @edition_error = nil
        config = File.join(File.dirname(path), "suada.yml")
        @config_open = unsaved.key?(config)
        rendered = @session.compile(text:, stylesheets:, unsaved:)
        @rendered = rendered
        @dependencies = rendered.inputs
        @titles = rendered.slides.to_h { |slide| [slide.key, slide.title] }
        @step_names = rendered.step_names
        @slides = (@session.parsed_deck || raise).slides.reject { |slide| rendered.files.key?(slide.key) }
        @errors = findings(rendered, unsaved)
        load_edition_files(config, unsaved) if rendered.project.configured && !File.symlink?(config)
      rescue BuildErrors => failure
        @errors = failure.errors
      end

      def depends_on?(file)
        @dependencies.to_a.include?(file) || @edition_files.include?(file) || stylesheets.include?(file)
      end

      def references
        raise ArgumentError, @edition_error if @edition_error
        config = File.join(File.dirname(path), "suada.yml")
        paths = stylesheets + @rendered&.files&.values.to_a + @edition_files
        paths << config if (@config_open || File.file?(config)) && !File.symlink?(config)
        paths.uniq
      end

      # A rename must also update files outside the edition used for preview.
      def load_edition_files(config, unsaved)
        parsed = @session.parsed_deck || return
        root = File.dirname(path)
        boundary = File.join(File.realpath(root), "")
        text = unsaved.fetch(config) { AssetResolver.read(config) }
        settings = Psych.safe_load(text)
        raise ArgumentError, "invalid editions" unless settings.is_a?(Hash) && settings["editions"].is_a?(Hash)
        settings.fetch("editions").each_value do |options|
          raise ArgumentError, "invalid edition settings" unless options.is_a?(Hash)
          replacements = options.fetch("replace", Edition::EMPTY)
          raise ArgumentError, "invalid edition replacements" unless replacements.is_a?(Hash)
          replacements.each_value do |name|
            raise ArgumentError, "invalid replacement path" unless name.is_a?(String) && !name.start_with?("/")
            file = File.absolute_path(name, root)
            real = File.exist?(file) || File.symlink?(file) ? File.realpath(file) : File.join(File.realpath(File.dirname(file)), File.basename(file))
            unless real.start_with?(boundary) && (!File.exist?(file) || File.file?(file))
              raise ArgumentError, "replacement must be a file inside the deck"
            end
            @edition_files << file
          end
          next unless options.key?("css")
          css = options.fetch("css")
          raise ArgumentError, "invalid edition stylesheet" unless css.is_a?(String) && !css.empty?
          alternate = parsed.with(settings: parsed.settings.merge(css:))
          @edition_files.concat(AssetResolver.new(alternate).files(:css).select { |file| File.realpath(file).start_with?(boundary) })
        end
      rescue ArgumentError, BuildError, SystemCallError, Psych::Exception => error
        @edition_error = error.message
      end
      private :load_edition_files

      def uses_slide_key?(name)
        @session.parsed_deck&.slides.to_a.any? { |slide| slide.key == name }
      end

      def slide_keys = @session.parsed_deck&.slides.to_a.map(&:key)

      def inferred_slide(name)
        parsed = @session.parsed_deck
        slide = parsed&.slides&.find { |item| item.key == name && !item.settings[:key] }
        [slide, parsed.files.fetch(name, path)] if parsed && slide
      end

      def source_locations(doc, point, reverse)
        root = File.dirname(path)
        line = point.fetch("line") + 1
        @rendered&.origins.to_a.filter_map do |origin|
          source = origin["source"]
          next unless source
          file = File.absolute_path(source.fetch("file"), root)
          declaration = origin.fetch("declaredAt")
          markdown = File.absolute_path(declaration.fetch("file"), root)
          if reverse
            next unless doc.path == file && source.fetch("lines").include?(line)
            row = declaration.fetch("line") - 1
            at = { line: row, character: 0 }
            { uri: LSP.uri(markdown), range: { start: at, end: at } }
          else
            next unless doc.path == markdown && declaration.fetch("line") == line
            next if doc.token_at(point)
            number = source.fetch("lines").first
            next unless number
            at = { line: number - 1, character: origin.fetch("removedPrefixes").first.length }
            { uri: LSP.uri(file), range: { start: at, end: at } }
          end
        end
      end

      def stylesheets
        parsed = @session.parsed_deck
        return [] unless parsed
        root = File.realpath(File.dirname(path)) + File::SEPARATOR
        AssetResolver.new(parsed).files(:css).select { |file| File.realpath(file).start_with?(root) }
      rescue BuildError, SystemCallError
        []
      end

      # A half-typed line drops its slide from the parsed deck, so take that slide from the last valid one.
      def local_slides
        return @slides if @rendered

        parsed = @session.parsed_deck&.slides.to_a
        (parsed + @slides.reject { |slide| parsed.any? { |current| current.key == slide.key } }).sort_by(&:line)
      end

      def slide_step(point)
        line = point.fetch("line") + 1
        slides = local_slides
        slide = slides.reverse_each.find { |s| s.line <= line } || slides.first
        return unless slide
        step = slide.steps.select { |s| s.line <= line }.max_by(&:line) || slide.steps.fetch(0)
        [slide, step]
      end

      def hover(point)
        line = lines.fetch(point.fetch("line"))
        column = offset(point) - @starts.fetch(point.fetch("line"))
        if (match = /\A:::.*?\buse=["']?([\w-]+)/.match(line)) && column.between?(match.begin(1), match.end(1))
          name = match[1].to_s
          help = Components.help(name) if Components.new(path).builtin?(name)
          return { contents: { kind: "markdown", value: help } } if help
        end
        slide, step = slide_step(point)
        trace = @rendered&.traces&.[]("#{slide.key}/#{step.number}") if slide && step
        { contents: { kind: "plaintext", value: trace } } if trace
      end

      def preview(point)
        slide, step = slide_step(point)
        rendered = @rendered
        return unless rendered && slide && step
        page = rendered.slides.find { |item| item.key == slide.key } || raise
        width, height = rendered.settings.fetch(:canvas) { Frontmatter::CANVASES.fetch(rendered.settings.fetch(:aspect_ratio, "16:9")) }
        previous = page.steps.fetch(step.number - 2).html if step.number > 1
        { width:, height:, previous:, html: page.steps.fetch(step.number - 1).html, css: rendered.css, line: step.line - 1,
          assets: rendered.assets.to_h { |name, file| [name.split("/").map { |part| URI.encode_uri_component(part) }.join("/"), LSP.uri(file)] } }
      end

      def symbols
        slides = local_slides
        result = [] #: Array[LSP::object]
        section = nil #: LSP::object?
        slides.each_with_index do |slide, i|
          first = slide.line - 1
          last = slides[i + 1]&.line || (lines.size + 2)
          selection = line_range(first)
          full = line_range(first, last - 2)
          if (name = slide.settings[:section])
            children = [] #: Array[LSP::object]
            section = { name:, kind: 3, selectionRange: selection, range: full.dup, children: }
            result << (section || raise)
          end
          item = { name: slide.key, kind: 5, range: full, selectionRange: selection }
          if section
            section[:children] << item
            section[:range][:end] = full[:end]
          else
            result << item
          end
        end
        result
      end

      def motion_candidates(slide, step, from)
        return [] unless slide && step

        deck = @rendered
        if deck
          page = deck.slides.find { |item| item.key == slide.key }
          return [] unless page
          frames = from ? page.steps.take(step.number - 1) : [page.steps.fetch(step.number - 1)]
          if from && step.number == 1 && page.index.positive? && page.steps.first.transition == "morph"
            frames = [deck.slides.fetch(page.index - 1).steps.fetch(-1)]
          end
          return frames.flat_map do |frame|
            Nokogiri::HTML5.fragment(frame.html).css("[data-k]").map { |node| node["data-k"].to_s }
          end.select { |key| Attributes::KEY.match?(key) }
        end
        steps = from ? slide.steps.take(step.number - 1) : [step]
        lines = steps.flat_map { |frame| frame.fragments.map(&:line) }
        tokens.select { |t| t.definition && t.kind == :element && lines.include?(position(t.start).fetch(:line) + 1) }.map(&:name)
      end

      def completion(point)
        index = point.fetch("line")
        prefix = lines.fetch(index)[0, offset(point) - @starts.fetch(index)].to_s
        case prefix
        when /\]\(#([^)\s]*)\z/ then return replacements(destinations, $1.to_s, point)
        when /!\[[^\]]*\]\(([^)\s]*)\z/ then return media($1.to_s, point, Fragment::Media::VIDEO + Fragment::Media::AUDIO)
        when /\A\s*<!--\s*\{.*"background"\s*:\s*"([^"]*)\z/ then return media($1.to_s, point)
        when /\A {0,3}(?:`{3,}|~{3,})\s*([ct]sv)\s*\{[^}]*\bcolumns=(?:"[^"]*|'[^']*|[^\s"'}]*)\z/
          return replacements(columns($1.to_s, index), prefix[/[^,=]*\z/].to_s.sub(/\A["']/, "").lstrip, point)
        when /\{[^}]*\bsrc=["']?([^"'\s}]*)\z/ then return replacements(files($1.to_s), $1.to_s, point)
        end
        if lines.first == "---" && index.positive? && !lines[1..index].to_a.include?("---")
          return media($1.to_s, point) if prefix =~ /\Alogo:\s+(\S*)\z/
          return replacements(SETTINGS.fetch($1.to_s, []), $2.to_s, point) if prefix =~ /\A(\w+):\s*(\S*)\z/

          return prefix.match?(/\A\w*\z/) ? replacements(Frontmatter::KEYS, prefix, point) : []
        end
        return [] unless prefix.match?(/\{[^}]*\z/)

        slide, step = slide_step(point)
        layouts = @session.layouts
        labels = case prefix
                 when /(?:\blayout\s*=\s*["']?|"layout"\s*:\s*")[^"'\s}]*\z/ then layouts.map(&:name) | AssetResolver::NAMED.keys
                 when /\bslot=["']?[\w-]*\z/
                   selected = step&.attrs&.[](:layout) || slide&.settings&.[](:layout)
                   contracts = selected ? layouts.select { |l| l.name == selected } : layouts
                   contracts.flat_map { |l| l.slots.keys }
                 when /\A:::.*\buse=["']?[\w-]*\z/
                   own = Dir.glob("*.html", base: File.join(File.dirname(path), "components")).map { |name| File.basename(name, ".html") }
                   Components::STYLES.values.flatten + own.grep(Attributes::KEY)
                 when /\b(from|call)=(?:["'][^"']*|[\w-]*)\z/
                   motion_candidates(slide, step, Regexp.last_match(1) == "from")
                 when /"transition"\s*:\s*"[^"]*\z/ then Attributes::TRANSITIONS
                 when /"widths"\s*:\s*"[^"]*\z/ then %w[2:1 1:2 3:2 2:3 1:2:1]
                 when /"(?:dim|skip|draft|footer|reveal)"\s*:\s*\w*\z/ then %w[true false]
                 else
                   options = case prefix
                             when /\A:::/ then Parser::SlotFence::OPTIONS
                             when /\A\+\+\+/ then Parser::StepSplitter::OPTIONS
                             when /\A {0,3}(?:`{3,}|~{3,})\s*[ct]sv\b/ then Parser::CodeAttributes::DATA_OPTIONS
                             when /\A {0,3}(?:`{3,}|~{3,})/ then Parser::CodeAttributes::OPTIONS
                             when /\A\s*<!--/ then Parser::PageSettings::KEYS.to_h { |key| [key.to_sym, nil] }
                             when /!\[[^\]]*\]\(([^)]*)\)\{[^}]*\z/
                               media = (Fragment::Media::VIDEO + Fragment::Media::AUDIO).include?(File.extname($1.to_s).downcase)
                               media ? Parser::BlockClassifier::MEDIA_OPTIONS : Parser::InlineSpans::IMAGE_OPTIONS
                             else Parser::InlineSpans::OPTIONS
                             end
                   name = prefix[/([\w-]+)(?:=|"\s*:\s*)(?:"[^"]*|'[^']*|[^\s"',}]*)\z/, 1]
                   values = options[name.to_sym] if name
                   if name.nil? then options.keys
                   elsif values.is_a?(Array) then values
                   else [] #: Array[String]
                   end
                 end
        replacements(labels.map(&:to_s).uniq.sort, prefix[/[\w-]*\z/].to_s, point)
      end

      private

      # The check command reports a mistake in the lint settings.
      def findings(rendered, unsaved)
        Lint.static(rendered, unsaved.merge(path => text))
      rescue UsageError
        []
      end

      def destinations
        local_slides.to_h { |slide| [slide.key, nil] }.merge(@titles).flat_map do |key, title|
          [[key, title], *@step_names.fetch(key, Edition::EMPTY).keys.map { |name| ["#{key}/@#{name}", title] }]
        end.to_h
      end

      def media(typed, point, types = [])
        found = files(typed, ImageResolver::EXTENSIONS + types) { |name| name.gsub(/[ ()%#?]/) { |char| format("%%%02X", char.ord) } }
        replacements(found, typed, point)
      end

      # List one directory at a time, as the path is typed. Only files inside the deck directory can be used.
      def files(typed, extensions = nil)
        directory = typed[%r{\A.*/}].to_s
        return [] if typed.start_with?("/") || directory.split("/").include?("..")

        root = File.join(File.dirname(path), URI::RFC2396_PARSER.unescape(directory))
        Dir.children(root).sort.filter_map do |name|
          folder = File.directory?(File.join(root, name))
          next if name.start_with?(".") || !(folder || extensions.nil? || extensions.include?(File.extname(name).downcase))

          directory + (block_given? ? yield(name) : name) + (folder ? "/" : "")
        end
      rescue SystemCallError
        []
      end

      # The header is the first line of the file, or of the fence if it names no file.
      def columns(language, index)
        src = lines.fetch(index)[/\bsrc=["']?([^"'\s}]+)/, 1]
        return [] if src && (src.start_with?("/") || src.split("/").include?(".."))

        header = src ? File.open(File.join(File.dirname(path), src), "r:BOM|UTF-8", &:gets) : lines[index + 1]
        text = header.to_s.scrub.chomp
        rows = Suada::DataTable.rows(text, Suada::DataTable.separator(text, language)) { return [] }
        rows.flat_map(&:last).reject { |name| name.empty? || name.match?(/[,"']/) }
      rescue SystemCallError
        []
      end

      # Editors guess the word to replace, and their guess stops at slashes, dots and hyphens.
      def replacements(labels, typed, point)
        finish = offset(point)
        range = range(finish - typed.length, finish)
        labels.map { |label, detail| { label:, detail:, textEdit: { range:, newText: label } }.compact }
      end
    end
  end
end
