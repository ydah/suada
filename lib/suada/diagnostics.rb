# frozen_string_literal: true

require "pathname"
require "json"
require "uri"
require_relative "errors"

module Suada
  module Diagnostics
    VERSION = "suada.diagnostics/1"
    FORMATS = %w[human json sarif github].freeze
    EXPLANATIONS = {
      "SU0000" => "Unclassified diagnostic. Read the message and help for the failing operation.",
      "SU0100" => "Suada could not read the source. Check that the deck path is readable and that the file is UTF-8.",
      "SU0101" => "Invalid frontmatter. Put flat key: value settings between the opening and closing --- lines.",
      "SU0102" => "Unknown frontmatter setting. Remove the key or use a supported spelling from the diagnostic help.",
      "SU0200" => "Invalid deck syntax. Check the reported Markdown block, attributes, or step boundary.",
      "SU0210" => "Raw HTML is not allowed. Use Markdown or move the HTML into a layout. Put speaker comments on their own line.",
      "SU0220" => "Invalid source excerpt. Use an empty fence with a local UTF-8 src and exactly one range or region.",
      "SU0221" => "Check unique step names and link destinations within the selected edition.",
      "SU0240" => "Check suada.yml, explicit slide keys, ordering, routes and budgets.",
      "SU0903" => "Distribution files or inputs differ from the recorded build. Rebuild the public edition.",
      "SU0904" => "Only use recorded visits with matching display content in the selected edition.",
      "SU0230" => "Invalid trace. Check frame IDs and token references against the trace data.",
      "SU0300" => "Invalid layout. Use a single section root and declare unique slots that accept the intended content.",
      "SU0301" => "Invalid slot contract. Use a valid name and one of the supported accepts and arity values.",
      "SU0400" => "Could not select a layout. Run suada layouts to see the available layouts and their contracts.",
      "SU0401" => "Unknown layout. Set the layout name to the basename of a file listed by suada layouts.",
      "SU0402" => 'Multiple layouts match. Set a layout with <!-- {"layout":"name"} --> or make the slot contracts distinct.',
      "SU0403" => "No layout matches. Review the listed failures and make the slide satisfy one layout's slots.",
      "SU0404" => "Wrong slot content. Move the block to a slot that accepts its kind or update the layout's accepts value.",
      "SU0405" => "Wrong number of items in a slot. Add or remove content or adjust the slot's arity.",
      "SU0406" => "Unassigned content. Add a matching slot to the layout or place the block in an explicit slot group.",
      "SU0500" => "Invalid motion markup. Check that keys, markers, and relative step references match the elements in the deck.",
      "SU0503" => "Missing origin element. Give the intended source its explicit key in an earlier step or remove from.",
      "SU0600" => "Invalid theme selector. Check that the selector refers to keys and slots that the deck actually contains.",
      "SU0601" => "Unknown slide key in a CSS selector. Use the slide's current key or remove the override.",
      "SU0700" => "Asset failure. Use readable local files and a writable output directory.",
      "SU0704" => "The SVG dimensions are missing or invalid. Set a viewBox, or positive absolute width and height, on the SVG root.",
      "SU0800" => "A lint check failed. Read the reported finding and inspect the corresponding slide.",
      "SU0801" => "Slide content overflows. Resize or move the reported element inside the canvas.",
      "SU0802" => "Text is too small. Use at least the equivalent of 24 px at a 1280 px canvas width.",
      "SU0803" => "Text contrast is too low. Choose a foreground and background with at least a 4.5:1 contrast ratio.",
      "SU0804" => "An image has no alternative text. Add a Markdown image description.",
      "SU0805" => "A step contains too many words. Move secondary details into the notes or another step.",
      "SU0806" => "A requested font did not load. Install or bundle it and repair its CSS reference.",
      "SU0807" => "No step selects this layout. Remove the unused layout or explicitly assign it.",
      "SU0808" => "A step exceeds the motion budget. Split up the glyph animation or shorten the animated text.",
      "SU0810" => "The canvas is larger than the venue screen. Select a smaller canvas or confirm the scaling.",
      "SU0811" => "The deck has an external resource. Bundle a local copy to present without a network.",
      "SU0812" => "The deck has no private speaker notes. Add comments wherever the presenter needs a reminder.",
      "SU0813" => "A step failed to load offline. Check its local resources and rebuild both the directory and single-file outputs.",
      "SU0814" => "Content overlaps a reserved area. Move it above the bottom margin or clear of the speaker video.",
      "SU0815" => "A link names a slide that is not in this deck, or a file that is not published with it. Correct the key, add the slide or link to an address on the Web.",
      "SU0816" => "Speaker notes written for another tool are visible on the slide. Move the text into an HTML comment.",
      "SU0817" => "A setting written for another tool has no effect. Write slide settings as a JSON object in an HTML comment.",
      "SU0818" => "The deck's CSS replaces the built-in styles. Set a theme to keep them, or style .suada-slide yourself.",
      "SU0819" => "Syntax for another tool is visible on the slide. Remove it or write the Suada form.",
      "SU0820" => "A link depends on the position of a slide. Set a key on that slide and link to the key.",
      "SU0821" => "An image file is larger than 2 MB, so the slide appears late on a slow connection. Resize the image or save it as JPEG or WebP.",
      "SU0822" => "Markdown leaves out table cells beyond the last column and footnotes that no text refers to. Add the column or the reference, or write \\| for a bar inside a cell.",
      "SU0823" => "The layout shows text above code and images, whatever their order in the Markdown. Put text that belongs below them into ::: {slot=below}, or name the stack layout, which keeps the order.",
      "SU0824" => "Browsers skip a CSS declaration or rule that they cannot read, and show no message. Look for a missing colon, semicolon, bracket or quotation mark, or a note that starts with //.",
      "SU1000" => "Plugin activation or execution failed. Check the project selection, installed gem, and operator permissions.",
      "SU0900" => "Publish verification failed. Build a fresh distribution before running the publish command.",
      "SU0901" => "A private speaker note appears in the distribution. Remove the copied text before publishing.",
      "SU0902" => "The distribution or publish command is unsafe or unreadable. Rebuild into a clean directory and check the command."
    }.freeze

    def self.report(errors, format: "human", color: false, base_dir: Dir.pwd)
      case format
      when "json" then json(errors, base_dir:)
      when "sarif" then sarif(errors, base_dir:)
      when "github" then errors.map { |error| github(error, base_dir:) }.join("\n")
      else errors.map { |error| self.format(error, color:, base_dir:) }.join
      end
    end

    class Collection
      LIMIT = 50
      attr_reader :errors

      def initialize(path)
        @path = path
        @errors = []
      end

      def add(error)
        # The parser and checker visit slides in separate passes. Keep the first 50 across both.
        @errors << error
        @errors.sort_by! { |e| [e.file == @path ? 0 : 1, e.file.to_s, e.line || 0, e.slide_number || 0] }
        @errors.pop if @errors.size > LIMIT
      end

      def recover
        yield
      rescue BuildError => error
        add(error)
        nil
      end
    end

    module FailFast
      def self.errors = [] #: Array[BuildError]
      def self.add(error) = raise(error)
      def self.recover = yield
    end

    def self.json(errors, base_dir: Dir.pwd)
      diagnostics = errors.map do |error|
        diagnostic = error.diagnostic
        related = diagnostic.related.map { |span| span.to_h.merge(file: relative_file(span, base_dir)&.to_s) }
        diagnostic.to_h.merge(span: diagnostic.span.to_h.merge(file: relative_file(error, base_dir)&.to_s), related:)
      end
      JSON.generate(version: VERSION, diagnostics:)
    end

    def self.format(error, color: false, base_dir: Dir.pwd)
      path = relative_file(error, base_dir)
      location = [path, error.line].compact.join(":") if path
      if error.slide_number
        slide = "slide #{error.slide_number}"
        slide += " ('#{error.slide_key}')" if error.slide_key
      end
      prefix = [location, slide, ("step #{error.step_number}" if error.step_number)].compact.join(", ")
      message = [prefix, error.message].reject(&:empty?).join(": ")
      label = "#{error.severity}:"
      label = "\e[#{error.severity == 'error' ? 31 : 33}m#{label}\e[0m" if color
      hint = color ? "\e[36mhelp:\e[0m" : "help:"
      "#{label} #{message}\n #{hint} #{error.help}\n"
    end

    def self.github(error, base_dir:)
      span = error.diagnostic.span
      properties = { title: error.code, file: relative_file(error, base_dir)&.to_s, line: span.line, col: span.column,
                     endLine: span.end_line, endColumn: span.end_column }.compact.map do |name, value|
        "#{name}=#{github_escape(value.to_s).gsub(':', '%3A').gsub(',', '%2C')}"
      end
      severity = error.severity == "info" ? "notice" : error.severity
      "::#{severity} #{properties.join(',')}::#{github_escape("#{error.message}\n#{error.help}")}"
    end

    def self.github_escape(value) = value.gsub("%", "%25").gsub("\r", "%0D").gsub("\n", "%0A")

    def self.sarif(errors, base_dir:)
      rules = errors.map(&:code).uniq.map do |code|
        { id: code, shortDescription: { text: EXPLANATIONS.fetch(code, "Suada build diagnostic") } }
      end
      results = errors.map do |error|
        level = error.severity == "info" ? "note" : error.severity
        result = { ruleId: error.code, level:, message: { text: "#{error.message}\n#{error.help}" } } #: Hash[Symbol, untyped]
        file = relative_file(error, base_dir)
        if file
          span = error.diagnostic.span
          artifact = file.absolute? ? { uri: file_uri(file.to_s) } : { uri: uri_path(file.to_s), uriBaseId: "%SRCROOT%" }
          location = { artifactLocation: artifact } #: Hash[Symbol, untyped]
          region = { startLine: span.line, startColumn: span.column, endLine: span.end_line, endColumn: span.end_column }.compact
          location[:region] = region if span.line
          result[:locations] = [{ physicalLocation: location }]
        end
        result
      end
      root = file_uri(File.expand_path(base_dir))
      root += "/" unless root.end_with?("/")
      JSON.generate(
        "$schema" => "https://json.schemastore.org/sarif-2.1.0.json",
        "version" => "2.1.0",
        "runs" => [{
          tool: { driver: { name: "Suada", informationUri: "https://github.com/ydah/suada", rules: } },
          originalUriBaseIds: { "%SRCROOT%" => { uri: root } },
          results:
        }]
      )
    end

    def self.uri_path(path) = URI.encode_uri_component(path).gsub("%2F", "/")

    def self.file_uri(path)
      encoded = uri_path(path)
      return "file:#{encoded}" if encoded.start_with?("//")

      encoded = "/#{encoded.sub(/\A([A-Za-z])%3A/, '\1:')}" unless encoded.start_with?("/")
      "file://#{encoded}"
    end

    def self.relative_file(error, base_dir)
      return unless error.file

      file = Pathname(File.expand_path(error.file, base_dir))
      base = Pathname(File.expand_path(base_dir))
      begin
        file.relative_path_from(base)
      rescue ArgumentError
        file
      end
    end
    private_class_method :relative_file, :github, :github_escape, :sarif, :uri_path, :file_uri
  end
end
