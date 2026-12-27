# frozen_string_literal: true

require "pathname"
require "uri"

module Suada
  class SourceResolver
    MARKER = %r{\A\s*(?:\#|//|--|;|/\*|<!--)\s*suada:(start|end) ([a-z][a-z0-9-]*)\s*(?:\*/|-->)?\s*\z}
    NOT_UTF8 = "expected UTF-8 text"
    SOURCE_OPTIONS = %i[src range region dedent].freeze

    def initialize(root, files = {}, unsaved = {}, cache = {})
      @root = File.expand_path(root)
      @files = files
      @unsaved = unsaved
      @cache = cache
      @sources = {}
      @references = {}
    end

    def inputs = @sources.keys

    def resolve(parsed, errors: Diagnostics::FailFast)
      moved = parsed.moved.dup
      next_cache = {} #: cache
      slides = parsed.slides.filter_map do |slide|
        file = @files.fetch(slide.key, parsed.path)
        resolved = resolve_slide(slide, file)
        next slide if resolved.equal?(slide)

        moved.delete(slide.number)
        saved = @cache[slide.number]
        next_cache[slide.number] = saved && saved == resolved ? saved : resolved
      rescue BuildError => error
        errors.add(error)
        nil
      end
      @cache.replace(next_cache)
      parsed.with(slides: slides.freeze, moved: moved.freeze)
    end

    def origins(frames, path)
      main = relative(path)
      chapters = @files.transform_values { |file| relative(file) }
      rows = [] #: Array[origin]
      frames.each do |frame|
        file = chapters.fetch(frame.source.key, main)
        collect(rows, frame, file, "")
      end
      rows.freeze
    end

    private

    def collect(rows, frame, file, prefix, groups = frame.assigned)
      groups.each do |name, items|
        items.each_with_index do |part, index|
          slot = prefix + name
          position = { "key" => frame.source.key, "step" => frame.step.number, "slot" => slot, "ordinal" => index }
          row = { "version" => "suada.origins/1", "position" => position.freeze, "kind" => part.kind.name,
                  "declaredAt" => { "file" => file, "line" => part.line }.freeze } #: origin
          ref = @references[[file, part.line]] if part.is_a?(Fragment::Code)
          row.merge!(ref) if ref
          rows << row.freeze
          next unless part.is_a?(Fragment::Component)

          child = frame.components[part]
          collect(rows, child || frame, file, "#{slot}[#{index}].", child ? child.assigned : { "body" => part.children })
        end
      end
    end

    def resolve_slide(slide, file)
      folder = File.dirname(file)
      steps = slide.steps.map do |step|
        parts = step.fragments.map { |part| resolve_part(part, file) }
        parts == step.fragments ? step : step.with(fragments: parts.freeze)
      rescue BuildError => error
        raise error.with_slide(slide.number, slide.key, step.number)
      end
      settings = slide.settings
      if folder != @root && (background = settings[:background]) && !Parser::PageSettings::COLOR.match?(background)
        settings = settings.merge(background: rebase(folder, background))
      end
      return slide if steps == slide.steps && settings == slide.settings

      slide.with(steps: steps.freeze, settings:)
    end

    def resolve_part(part, file)
      case part
      when Fragment::Code
        return excerpt(part, file) if part.attrs[:src]
      when Fragment::Component, Fragment::SlotGroup
        children = part.children.map { |child| resolve_part(child, file) }
        return part.with(children: children.freeze) if children != part.children
      when Plugins::CachedImage
        return part
      when Fragment::Image, Fragment::Media
        folder = File.dirname(file)
        unless folder == @root
          attrs = part.attrs.dup
          %i[poster captions].each { |name| attrs[name] = rebase(folder, attrs[name]) if attrs[name] }
          return part.with(src: rebase(folder, part.src), attrs: attrs.freeze)
        end
      end
      part
    end

    def rebase(folder, src)
      return src if src.match?(%r{\A(?:/|[a-z][a-z0-9+.\-]*:)}i)

      relative(folder).split("/").map { |name| URI.encode_uri_component(name) }.join("/") + "/" + src
    end

    def relative(path)
      Pathname(path).relative_path_from(Pathname(@root)).to_s.freeze
    end

    def excerpt(part, file)
      src = part.attrs.fetch(:src)
      raise ArgumentError, "expected a relative src" if src.match?(%r{\A(?:/|[a-z][a-z0-9+.\-]*:)|[\\\x00]}i)

      path = File.absolute_path(src, File.dirname(file))
      lines = @sources[path] ||= read(path)
      indexes = selection(lines, part.attrs)
      selected = indexes.map { |number| lines.fetch(number - 1) }
      prefix = part.attrs[:dedent] ? common_indent(selected) : ""
      removed = selected.map { |line| line.start_with?(prefix) ? prefix : "" }
      code = selected.map { |line| line.delete_prefix(prefix) }.join
      language = part.lang
      if language && DataTable::SEPARATORS.key?(language)
        html = DataTable.html(code, language, part.attrs[:columns]) do |index, message, help|
          raise BuildError.new(kind: :parse, file: index ? path : file, line: index ? indexes.fetch(index, 1) : part.line, message:, help:)
        end
        return Fragment::Table.new(part.line, html)
      end
      @references[[relative(file), part.line]] = {
        "source" => { "file" => relative(path), "lines" => indexes.freeze }.freeze,
        "removedPrefixes" => removed.freeze, "k" => part.attrs[:k]
      }.freeze
      part.with(source: code.freeze, attrs: part.attrs.except(*SOURCE_OPTIONS).freeze)
    rescue SystemCallError, ArgumentError => error
      related = [] #: Array[Span]
      if lines && path && !lines.empty?
        related << Span.new(file: path, line: lines.length, column: nil, end_line: nil, end_column: nil)
      end
      reason, help = error.message, "select a valid range or region in a local UTF-8 file inside the deck directory"
      reason, help = Hint.system(error), "write the path from the folder of this Markdown file" if error.is_a?(SystemCallError)
      help = "save the file as UTF-8, which Excel lists as CSV UTF-8" if reason == NOT_UTF8 && part.lang == "csv"
      raise BuildError.new(kind: :parse, code: "SU0220", file:, line: part.line, related:, message: "#{src}: #{reason}", help:)
    end

    def read(path)
      real = File.realpath(path)
      unless real.start_with?(File.join(File.realpath(@root), "")) && File.file?(real)
        raise ArgumentError, "expected a regular file inside the deck directory"
      end
      text = @unsaved.fetch(path) { @unsaved.fetch(real) { File.binread(real) } }.dup.force_encoding(Encoding::UTF_8)
      raise ArgumentError, NOT_UTF8 unless text.valid_encoding? && !text.include?("\0")
      Source.from_text(path, text).lines
    end

    def selection(lines, attrs)
      return region(lines, attrs[:region]) if attrs[:region]

      range = attrs.fetch(:range)
      return (1..lines.length).to_a if range == "all"

      match = /\A([1-9]\d*)(?:-([1-9]\d*))?\z/.match(range)
      first = match&.[](1).to_i
      last = (match&.[](2) || first).to_i
      unless first.between?(1, last) && last <= lines.length
        raise ArgumentError, "range '#{range}' is invalid for #{lines.length} lines"
      end
      (first..last).to_a
    end

    def region(lines, name)
      regions = {} #: Hash[String, Range[Integer]]
      stack = [] #: Array[[String, Integer]]
      markers = Set.new #: Set[Integer]
      lines.each_with_index do |line, index|
        match = MARKER.match(line)
        next unless match

        markers << (index + 1)
        id = match[2]
        if match[1] == "start"
          stack << [id, index + 2]
        else
          opening = stack.pop
          raise ArgumentError, "unmatched region end #{id}" unless opening && opening.first == id
          raise ArgumentError, "duplicate region #{id}" if regions.key?(id)
          regions[id] = opening.last..index
        end
      end
      raise ArgumentError, "unterminated region #{stack.last.first}" unless stack.empty?
      range = regions[name] || raise(ArgumentError, "unknown region #{name}")
      range.reject { |number| markers.include?(number) }
    end

    def common_indent(lines)
      indents = lines.reject { |line| line.strip.empty? }.map { |line| line[/\A[ \t]*/].to_s }
      first, last = indents.minmax
      return "" unless first && last

      length = 0
      length += 1 while length < first.length && first[length] == last[length]
      first[0, length].to_s.freeze
    end
  end
end
