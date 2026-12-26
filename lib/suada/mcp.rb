# frozen_string_literal: true

require "json"

module Suada
  class MCP
    PROTOCOL = "2025-11-25"
    EMPTY = {} #: Hash[String, parameter]
    EMPTY.freeze
    DOCS = File.expand_path("../../docs", __dir__ || raise)
    REFERENCES = { "syntax" => %w[syntax], "components" => %w[standard-components structures diagrams stopwatch] }.freeze
    PATH = { type: "string", description: "Markdown deck path relative to the workspace root" }.freeze
    KEY = { type: "string", description: "Slide key, such as intro" }.freeze
    STEP = { type: "integer", minimum: 1, description: "One-based step number" }.freeze
    POSITION = { "path" => PATH, "key" => KEY, "step" => STEP }.freeze
    PUBLIC_DECK = { "path" => PATH, "edition" => { type: "string", description: "Public edition name" } }.freeze
    ADDRESS = { type: "string", description: "key/step or key/@name" }.freeze
    TOOLS = {
      "public_outline" => ["Read a public edition without notes.", PUBLIC_DECK],
      "compare_steps" => ["Compare two rendered steps of a public edition.", PUBLIC_DECK.merge("left" => ADDRESS, "right" => ADDRESS, "visual" => { type: "boolean", description: "Count changed pixels using local Chrome" })],
      "check" => ["Check a deck and return its versioned JSON diagnostics.", { "path" => PATH }],
      "lint" => ["Find text that overflows, is too small or is hard to read, using local Chrome. Return versioned JSON diagnostics.", { "path" => PATH }],
      "layouts" => ["List layout names, priorities and slot contracts for a deck.", { "path" => PATH }],
      "explain" => ["Explain how Suada selected the layout at a slide and step.", POSITION],
      "render_step" => ["Capture the specified slide and step as a PNG image.", POSITION],
      "syntax" => ["Read the Markdown, layout and motion syntax reference for this version of Suada.", EMPTY],
      "components" => ["Read an example of each built-in component, such as an agenda, a timeline or a diagram.", EMPTY]
    }.freeze

    def initialize(root)
      @root = File.realpath(root)
      raise UsageError, "MCP root must be a directory" unless File.directory?(@root)
      @state = :new
    rescue SystemCallError
      raise UsageError, "MCP root must be a readable directory"
    end

    def run
      $stdout.sync = true
      $stdin.each_line do |line|
        reply = response(line)
        $stdout.puts(JSON.generate(reply)) if reply
      end
    end

    private

    def response(line)
      msg = JSON.parse(line)
      unless msg.is_a?(Hash) && msg["jsonrpc"] == "2.0" && msg["method"].is_a?(String)
        return error(nil, -32_600, "Invalid request")
      end
      method = msg.fetch("method")
      unless msg.key?("id")
        @state = :ready if method == "notifications/initialized" && @state == :initializing
        return
      end
      id = msg.fetch("id")
      return error(nil, -32_600, "Invalid request ID") unless id.is_a?(Integer) || id.is_a?(String)
      params = msg.fetch("params", EMPTY)
      return error(id, -32_602, "Expected an object for params") unless params.is_a?(Hash)

      result = case method
               when "ping" then EMPTY
               when "initialize"
                 return error(id, -32_600, "Already initialized") unless @state == :new
                 unless params["protocolVersion"].is_a?(String) && params["capabilities"].is_a?(Hash) &&
                        params["clientInfo"].is_a?(Hash)
                   return error(id, -32_602, "Expected protocolVersion, capabilities and clientInfo")
                 end
                 @state = :initializing
                 { protocolVersion: PROTOCOL, capabilities: { tools: EMPTY }, serverInfo: { name: "suada", version: VERSION } }
               else
                 return error(id, -32_600, "Initialize the MCP connection first") unless @state == :ready
                 case method
                 when "tools/list" then { tools: list }
                 when "tools/call"
                   name = params["name"]
                   return error(id, -32_602, "Unknown tool") unless name.is_a?(String) && TOOLS.key?(name)
                   invoke(name, params.fetch("arguments", EMPTY))
                 else return error(id, -32_601, "Method not found")
                 end
               end
      { jsonrpc: "2.0", id:, result: }
    rescue JSON::ParserError
      error(nil, -32_700, "Parse error")
    rescue StandardError => e
      $stderr.puts "MCP request failed (#{e.class})"
      error(id, -32_603, "Internal error")
    end

    def error(id, code, message) = { jsonrpc: "2.0", id:, error: { code:, message: } }

    def list
      TOOLS.map do |name, (description, properties)|
        { name:, description:, inputSchema: { type: "object", properties:, required: properties.keys - ["visual"], additionalProperties: false } }
      end
    end

    def deck_path(input)
      if input.empty? || Pathname.new(input).absolute? || input.include?("\0") || File.extname(input).downcase != ".md"
        raise UsageError, "Use a workspace-relative .md file"
      end
      path = File.realpath(File.join(@root, input))
      unless path.start_with?(File.join(@root, "")) && File.file?(path) && File.extname(path).downcase == ".md"
        raise UsageError, "Deck must be a Markdown file inside the workspace"
      end
      path
    rescue SystemCallError, ArgumentError
      raise UsageError, "Deck must be a readable Markdown file inside the workspace"
    end

    def invoke(name, args)
      properties = TOOLS.fetch(name).last
      unless args.is_a?(Hash) && (args.keys - properties.keys).empty? && (properties.keys - args.keys - ["visual"]).empty?
        raise UsageError, "Expected arguments: #{properties.keys.join(', ')}"
      end
      properties.each do |key, schema|
        next if key == "visual" && !args.key?(key)

        value = args.fetch(key)
        valid = case schema[:type]
                when "integer" then value.is_a?(Integer) && value.positive?
                when "boolean" then [true, false].include?(value)
                else value.is_a?(String)
                end
        raise UsageError, "Invalid #{key}: expected #{schema.fetch(:type)}" unless valid
      end
      if (files = REFERENCES[name])
        return text(files.map { |file| File.read(File.join(DOCS, "#{file}.md"), encoding: "UTF-8") }.join("\n"))
      end

      path = deck_path(args.fetch("path"))
      case name
      when "public_outline", "compare_steps"
        require_relative "delivery"
        deck = Suada.compile(path, edition: args.fetch("edition"))
        raise UsageError, "Choose a public edition" unless deck.purpose == "public"
        return text(JSON.generate(Delivery.summary(deck))) if name == "public_outline"

        frames = %w[left right].map { |key| Delivery.frame(deck, args.fetch(key)) }
        left = Delivery.step(frames.fetch(0))
        right = Delivery.step(frames.fetch(1))
        keys = left.fetch(:elements).keys | right.fetch(:elements).keys
        changed = keys.reject { |key| left.fetch(:elements)[key] == right.fetch(:elements)[key] }
        result = { left:, right:, changed: } #: settings
        result[:changedPixels] = BrowserOutput.changed_pixels(deck, frames) if args["visual"]
        text(JSON.generate(result))
      when "check" then text(Diagnostics.json(Suada.diagnostics(path), base_dir: @root))
      when "lint" then text(Diagnostics.json(Lint.run(Pipeline::Session.new(path, preview: true).compile, path), base_dir: @root))
      when "layouts"
        parsed = Deck::Parsed.parse(Source.read(path), errors: Diagnostics::Collection.new(path))
        layouts = AssetResolver.new(parsed).files(:layouts).map do |file|
        layout = Pipeline.parse_layout(file, AssetResolver.read(file), parsed.plugins.slots)
          slots = layout.slots.values.map { |slot| { name: slot.name, accepts: slot.accepts_label, arity: slot.arity.to_s } }
          { name: layout.name, priority: layout.priority, slots: }
        end
        text(JSON.generate(layouts))
      else
        deck = Suada.compile(path)
        key, number = args.fetch("key"), args.fetch("step")
        slide = deck.slides.find { |item| item.key == key }
        step = slide.steps[number - 1] if slide && number <= slide.steps.size
        raise UsageError, "Unknown slide or step: #{key}/#{number}" unless slide && step
        return text(deck.traces.fetch("#{key}/#{number}")) if name == "explain"

        image = BrowserOutput.step_png(deck, slide, step)
        { content: [{ type: "image", mimeType: "image/png", data: image }] }
      end
    rescue BuildError => e
      return text("Cannot compile the public edition").merge(isError: true) if %w[compare_steps public_outline].include?(name)
      text(Diagnostics.json(e.is_a?(BuildErrors) ? e.errors : [e], base_dir: @root)).merge(isError: true)
    rescue UsageError => e
      text(e.message).merge(isError: true)
    end

    def text(value) = { content: [{ type: "text", text: value }] }
  end
end
