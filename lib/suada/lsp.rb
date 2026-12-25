# frozen_string_literal: true

require "uri"
require_relative "lsp/keys"
require_relative "lsp/document"
require_relative "lsp/deck"

module Suada
  class LSP
    EMPTY_PARAMS = {} #: params
    EMPTY_PARAMS.freeze
    CAPABILITIES = {
      positionEncoding: "utf-16", textDocumentSync: { openClose: true, change: 2 },
      completionProvider: { triggerCharacters: ["=", '"', "{", "(", "#", "/"] }, hoverProvider: true,
      definitionProvider: true, referencesProvider: true, renameProvider: true, codeActionProvider: true, documentSymbolProvider: true
    }.freeze

    def self.uri(path)
      path = path.tr("\\", "/") if Gem.win_platform?
      path = "/#{path}" if %r{\A[A-Za-z]:/}.match?(path)
      encoded = URI.encode_uri_component(path).gsub("%2F", "/").sub(%r{\A/([A-Za-z])%3A(?=/)}, '/\1:')
      "file://#{encoded}"
    end

    def initialize(input = $stdin, output = $stdout)
      @input, @output = input.binmode, output.binmode
      @documents = {}
      @published = {}
      @shutdown = false
      @versioned_edits = false
    end

    def run
      while (frame = read_frame)
        begin
          message = JSON.parse(frame)
        rescue JSON::ParserError
          write(id: nil, error: { code: -32700, message: "Invalid JSON" })
          next
        end
        unless message.is_a?(Hash) && message["jsonrpc"] == "2.0" && message["method"].is_a?(String)
          write(id: nil, error: { code: -32600, message: "Invalid request" })
          next
        end
        return @shutdown ? 0 : 1 if message["method"] == "exit"
        handle(message)
      end
      0
    rescue IOError, SystemCallError, ArgumentError => e
      $stderr.puts "suada lsp: #{e.message}"
      1
    end

    private

    def read_frame
      size = 0
      length = nil #: Integer?
      loop do
        line = @input.gets("\n", 8193)
        return if !line && size.zero?
        raise EOFError, "incomplete header" unless line
        size += line.bytesize
        raise ArgumentError, "invalid header" if size > 8192 || !line.end_with?("\r\n")
        break if line == "\r\n"
        name, value = line.chomp.split(":", 2)
        raise ArgumentError, "invalid header" unless value
        next unless name.to_s.casecmp?("Content-Length")
        raise ArgumentError, "invalid Content-Length" if length || !/\A\s*\d{1,8}\s*\z/.match?(value)
        length = value.to_i
      end
      raise ArgumentError, "invalid Content-Length" unless length && length.between?(1, Document::LIMIT * 2)
      payload = @input.read(length)
      raise EOFError, "incomplete body" unless payload && payload.bytesize == length
      payload
    end

    def write(fields)
      body = JSON.generate(fields.merge(jsonrpc: "2.0"))
      @output.write("Content-Length: #{body.bytesize}\r\n\r\n#{body}")
      @output.flush
    end

    def handle(message)
      id = message["id"]
      if @shutdown
        write(id:, error: { code: -32600, message: "Server has shut down" }) if message.key?("id")
        return
      end
      params = message["params"] || EMPTY_PARAMS
      raise ArgumentError, "expected parameter object" unless params.is_a?(Hash)
      result = dispatch(message.fetch("method"), params)
      write(id:, result:) if message.key?("id")
    rescue IndexError, ArgumentError, TypeError, URI::InvalidURIError => e
      write(id:, error: { code: -32602, message: e.message }) if message.key?("id")
    rescue SystemCallError, EncodingError => e
      write(id:, error: { code: -32603, message: e.message }) if message.key?("id")
    rescue NotImplementedError
      write(id:, error: { code: -32601, message: "Method not found" }) if message.key?("id")
    end

    def dispatch(method, params)
      meta = params["textDocument"] || {}
      raise ArgumentError, "invalid textDocument" unless meta.is_a?(Hash)
      uri = meta["uri"]
      if method.start_with?("textDocument/") || method == "suada/preview"
        raise ArgumentError, "expected a document URI" unless uri.is_a?(String)
      end
      doc = @documents[uri]
      point = params["position"]
      if %w[textDocument/completion textDocument/hover textDocument/definition textDocument/references textDocument/rename suada/preview].include?(method)
        raise ArgumentError, "invalid position" unless point.is_a?(Hash)
        doc&.offset(point)
      end
      case method
      when "initialize"
        @versioned_edits = params.dig("capabilities", "workspace", "workspaceEdit", "documentChanges") == true
        { capabilities: CAPABILITIES, serverInfo: { name: "suada", version: VERSION } }
      when "initialized", "$/cancelRequest" then nil
      when "shutdown" then @shutdown = true; nil
      when "textDocument/didOpen"
        kind = URI.parse(uri).path.to_s.downcase.end_with?(".md", ".markdown", ".suada") ? Deck : Document
        doc = kind.new(uri, meta.fetch("text"), meta.fetch("version"))
        @documents[uri] = doc
        refresh(doc) if doc.is_a?(Deck)
        owners(doc).each { |deck| refresh(deck) }
      when "textDocument/didChange"
        if doc && doc.change(params.fetch("contentChanges"), meta.fetch("version"))
          refresh(doc) if doc.is_a?(Deck)
          owners(doc).each { |deck| refresh(deck) }
        end
      when "textDocument/didClose"
        @documents.delete(uri)
        publish(doc, {}) if doc.is_a?(Deck)
        owners(doc).each { |deck| refresh(deck) } if doc
      when "textDocument/documentSymbol" then doc.is_a?(Deck) ? doc.symbols : []
      when "textDocument/completion" then doc.is_a?(Deck) ? doc.completion(point) : []
      when "textDocument/hover" then doc.hover(point) if doc.is_a?(Deck)
      when "suada/preview" then doc.preview(point) if doc.is_a?(Deck)
      when "textDocument/definition", "textDocument/references", "textDocument/rename"
        navigation(doc, point, method, params["newName"]) if doc
      when "textDocument/codeAction"
        area = params.fetch("range")
        raise ArgumentError, "invalid range" unless area.is_a?(Hash)
        doc&.offset(area.fetch("start"))
        doc&.offset(area.fetch("end"))
        doc ? actions(uri, area) : []
      else raise NotImplementedError
      end
    end

    def document_for(path)
      @documents.values.find { |doc| doc.path == path } || Document.new(LSP.uri(path), File.binread(path, Document::LIMIT + 1).to_s.force_encoding(Encoding::UTF_8))
    end

    def refresh(deck)
      stylesheets = @documents.values.select(&:css?).to_h { |css| [css.path, css.text] }
      deck.compile(stylesheets, @documents.values.to_h { |d| [d.path, d.text] })
      grouped = {} #: published
      deck.errors.each do |error|
        value = error.diagnostic
        doc = error.file && error.file != deck.path && File.file?(error.file) ? document_for(error.file) : deck
        value = doc.correction(value) || value if value.fixes.empty?
        range = doc.span_range(value.span.to_h)
        item = { range:, severity: { "warning" => 2, "info" => 3 }.fetch(value.severity, 1),
                 code: value.code, source: "suada", message: "#{value.message}\n#{value.help}" }
        (grouped[doc.uri] ||= []) << [item, value.fixes]
      end
      publish(deck, grouped.merge(deck.uri => grouped.fetch(deck.uri, [])))
    end

    def publish(deck, current)
      old = @published.delete(deck.uri) || {}
      @published[deck.uri] = current unless current.empty?
      (old.keys | current.keys).each do |uri|
        diagnostics = @published.values.flat_map { |group| group.fetch(uri, []).map(&:first) }.uniq
        params = { uri:, diagnostics: } #: object
        params[:version] = deck.version if uri == deck.uri
        write(method: "textDocument/publishDiagnostics", params:)
      end
    end

    def actions(uri, range)
      start, finish = %w[start end].map { |k| range.fetch(k).values_at("line", "character") }
      @published.values.flat_map do |group|
        group.fetch(uri, []).flat_map do |diagnostic, fixes|
          at = diagnostic.fetch(:range)
          next [] if (at[:end].values_at(:line, :character) <=> start).negative? || (at[:start].values_at(:line, :character) <=> finish).positive?
          fixes.map do |fix|
            changes = {} #: Hash[String, Array[object]]
            fix.fetch(:edits).each do |edit|
              span = edit.fetch(:span)
              doc = document_for(span.fetch(:file))
              (changes[doc.uri] ||= []) << { range: doc.span_range(span), newText: edit.fetch(:text) }
            end
            { title: fix.fetch(:title), kind: "quickfix", diagnostics: [diagnostic], edit: { changes: } }
          end
        end
      end.uniq
    end

    def owners(doc)
      @documents.values.filter_map { |d| d if d.is_a?(Deck) && d != doc && d.depends_on?(doc.path) }
    end

    def neighboring_deck(doc)
      dir = File.dirname(doc.path)
      [dir, File.dirname(dir)].each do |folder|
        path = File.join(folder, "deck.md")
        next unless File.file?(path)
        source = document_for(path)
        deck = Deck.new(source.uri, source.text, 0)
        deck.compile
        return deck if deck.depends_on?(doc.path)
      end
      nil
    end

    # Finds where to write the key of a slide that takes its key from its heading or number.
    def new_key(deck, name, new_name)
      slide, file = deck.inferred_slide(name) || raise
      source = document_for(file)
      settings = slide.settings[:line]
      at = source.offset({ "line" => (settings || slide.line) - 1, "character" => 0 })
      text = %(<!-- {"key":"#{new_name}"} -->\n)
      if settings
        at = (source.text.index("{", at) || raise) + 1
        text = %("key":"#{new_name}"#{',' unless source.text[at..].to_s.lstrip.start_with?('}')})
      end
      unsaved = @documents.values.to_h { |d| [d.path, d.text] }.merge(file => source.text.dup.insert(at, text))
      edited = Deck.new(deck.uri, unsaved.fetch(deck.path, deck.text), 0)
      edited.compile({}, unsaved)
      unless edited.slide_keys == deck.slide_keys.map { |key| key == name ? new_name : key }
        raise ArgumentError, "another slide with the same heading would get the key '#{name}'; add a key to that slide first"
      end
      [source, at, text]
    end

    def navigation(doc, point, method, new_name)
      decks = owners(doc)
      decks << doc if doc.is_a?(Deck)
      unless method == "textDocument/rename"
        sources = decks.flat_map { |deck| deck.source_locations(doc, point, method == "textDocument/references") }
        return sources.uniq unless sources.empty?
      end
      token = doc.token_at(point)
      return unless token
      if decks.empty? && doc.css? && (deck = neighboring_deck(doc))
        decks << deck
      end
      docs = (decks + decks.flat_map(&:references).uniq.map { |file| document_for(file) }).uniq(&:uri)
      locations = docs.flat_map do |source|
        source.tokens.filter_map do |t|
          next unless t.kind == token.kind && t.name == token.name
          [t, { uri: source.uri, range: source.range(t.start, t.finish) }] #: [Keys::Token, object]
        end
      end
      return locations.map(&:last) if method == "textDocument/references"
      definitions = locations.select { |t, _| t.definition }
      if method == "textDocument/definition"
        if definitions.empty? && token.kind == :slide
          return decks.filter_map do |deck|
            slide = deck.symbols.flat_map { |s| s[:children] || [s] }.find { |s| s[:name] == token.name }
            { uri: deck.uri, range: slide.fetch(:selectionRange) } if slide
          end
        end
        definitions.sort_by! { |t, loc| [loc[:uri] == doc.uri ? 0 : 1, t.start <= token.start ? 0 : 1, (t.start - token.start).abs] }
        return definitions.map { |_, loc| loc }
      end
      owner = decks.find { |deck| deck.inferred_slide(token.name) } if definitions.empty? && token.kind == :slide
      return if definitions.empty? && !owner
      raise ArgumentError, "invalid explicit key" unless new_name.is_a?(String) && Attributes::KEY.match?(new_name)
      occupied = token.kind == :slide && decks.any? { |deck| deck.uses_slide_key?(new_name) }
      occupied ||= docs.any? { |source| source.tokens.any? { |t| t.definition && t.kind == token.kind && t.name == new_name } }
      if new_name != token.name && occupied
        raise ArgumentError, "key '#{new_name}' already exists"
      end
      changes = {} #: Hash[String, Array[object]]
      locations.each { |_, loc| (changes[loc[:uri]] ||= []) << { range: loc[:range], newText: new_name } }
      if owner
        source, at, text = new_key(owner, token.name, new_name)
        (changes[source.uri] ||= []) << { range: source.range(at, at), newText: text }
      end
      return { changes: } unless @versioned_edits

      edits = changes.map do |uri, ranges|
        { textDocument: { uri:, version: @documents[uri]&.version }, edits: ranges }
      end
      { documentChanges: edits }
    end
  end
end
