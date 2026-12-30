# frozen_string_literal: true

require "optparse"
require "open3"
require "shellwords"
require "tempfile"
require_relative "scaffold"

module Suada
  autoload :BrowserOutput, "#{__dir__}/browser_output"
  autoload :Preflight, "#{__dir__}/preflight"
  autoload :Publisher, "#{__dir__}/publisher"
  autoload :Server, "#{__dir__}/server"
  autoload :Watcher, "#{__dir__}/watcher"

  module CLI
    COMMANDS = {
      "compare" => "[DECK] --left NAME --right NAME",
      "trace" => "INPUT --key KEY -o FILE [--split N] [--range START-END] [--map]",
      "translations" => "[DECK] --target FILE [--update]",
      "plugin-test" => "[DECK]",
      "snippets" => "[DECK] --check|--update",
      "rehearse" => "[DECK] [--route NAME] [--from KEY] [--limit TIME] [--recoverable] [--resume ID] [--remote] [--team] [--follow-edition NAME]",
      "build" => "[DECK] [-o DIR | --single-file FILE] [--watch] [--reader] [--base-url URL] [--manifest-version 2|3]", "check" => "[DECK]", "layouts" => "[DECK] [--explain KEY[/STEP] | --snapshot | --diff]",
      "new" => "NAME [--theme light|dark|talk]", "preview" => "[DECK] [--port N] [--no-open] [--editor NAME]",
      "present" => "[DECK] [--port N] [--no-open] [--remote] [--team] [--follow-edition NAME] [--route NAME] [--recoverable] [--resume ID] [--record-run] [--limit TIME]", "export" => "bundle|pdf|png|webp|pptx|handout|video [DECK] -o PATH [--steps last|all|keyframes] [--slides LIST] [--scale N] [--notes] [--editable] [--mixed] [--report FILE] [--fps N] [--hold 1.5s] [--run ID] [--audio FILE] [--captions FILE] [--chapters] [--formats LIST] [--licenses FILE]",
      "lint" => "[DECK]", "preflight" => "[DECK] [--screen WIDTHxHEIGHT] [--offline] [--report FILE] [--reserve-bottom PX]", "publish" => "[DECK] [--dir DIR] -- COMMAND [ARG...]",
      "lsp" => "", "mcp" => "[--root DIRECTORY]", "doctor" => "", "explain" => "CODE|RULE|COMPONENT", "model" => "[DECK]",
      "migrate" => "[DECK] [--from marp|slidev|quarto] [--dry-run | -o FILE] [--download] [--notes legacy|step]", "version" => "", "help" => "[COMMAND]"
    }.freeze
    SUMMARIES = {
      "new" => "create a deck", "preview" => "show the deck and reload it when you save", "check" => "find errors in the source",
      "lint" => "find text that overflows, is too small or is hard to read", "present" => "open the presenter and audience windows",
      "build" => "write a website or a single HTML file", "export" => "write PDF, PowerPoint, images, video or handouts",
      "doctor" => "check for Chrome and the other optional tools", "preflight" => "check the deck against the venue's screen", "rehearse" => "present and record your timing",
      "layouts" => "list layouts and explain which one a slide uses", "explain" => "explain an error code or show how to write a component", "publish" => "verify a build, then run your deploy command",
      "compare" => "compare two editions", "translations" => "compare a deck with its translation", "snippets" => "check quoted code for changes",
      "trace" => "make slides from a recording or benchmark data", "model" => "print the deck as JSON", "migrate" => "update old syntax",
      "plugin-test" => "check a plugin", "lsp" => "start the language server for editors", "mcp" => "start the MCP server for AI tools",
      "version" => "print the version", "help" => "show the options of a command"
    }.freeze
    EXPORTS = %w[bundle pdf png webp pptx handout video].freeze
    PATHS = { "bundle" => "delivery", "pdf" => "talk.pdf", "png" => "images", "webp" => "images", "pptx" => "talk.pptx", "handout" => "handout.pdf", "video" => "talk.mp4" }.freeze
    EXTENSIONS = { ".pdf" => "pdf", ".html" => "handout", ".pptx" => "pptx", ".mp4" => "video", ".webm" => "video", ".gif" => "video", ".png" => "png", ".webp" => "webp" }.freeze
    # What other tools call these commands and formats.
    SYNONYMS = {
      "preview" => %w[serve server start dev watch open view show run], "new" => %w[init create generate], "check" => %w[validate verify test], "migrate" => %w[convert import],
      "build" => %w[site web], "build --single-file talk.html" => %w[html], "present" => %w[presenter speaker], "export pdf" => %w[pdf print], "export png" => %w[png jpg jpeg image images],
      "export webp" => %w[webp], "export pptx" => %w[pptx ppt powerpoint], "export video" => %w[video mp4 webm gif], "export handout" => %w[handout handouts], "export" => %w[render]
    }.freeze
    EDITION_COMMANDS = %w[plugin-test build check layouts preview present rehearse export lint preflight publish model snippets].freeze
    DIAGNOSTIC_COMMANDS = %w[translations plugin-test trace snippets rehearse build check layouts present export lint preflight publish model migrate].freeze

    def self.start(argv)
      args = argv.dup
      separator = args.index("--")
      delegated = [] #: Array[String]
      delegated = args.slice!(separator..).to_a.drop(1) if separator
      # Ruby takes ~name for a home directory. The shell has already replaced those, so this is a file.
      args = args.map { |arg| arg.match?(%r{\A~[^/]}) ? "./#{arg}" : arg }
      no_color = args.delete("--no-color")
      color = $stderr.tty? && !ENV.key?("NO_COLOR") && !no_color
      cmd = args.shift
      return help(args.shift) if [nil, "help", "-h", "--help"].include?(cmd)
      return help(cmd) if args.include?("--help") || args.include?("-h")
      return puts(VERSION) || 0 if %w[version --version -v].include?(cmd) && args.empty?

      raise UsageError, "'#{cmd}' is not a command\nto show this deck, run suada preview #{shell(cmd)}" if cmd.to_s.end_with?(".md") && File.file?(cmd.to_s)
      raise UsageError, unknown("command", cmd, COMMANDS.keys) unless COMMANDS.key?(cmd)
      raise UsageError, "-- COMMAND is only supported by publish" if !delegated.empty? && cmd != "publish"

      options = { theme: "light", dir: "dist", port: 0, open: true } #: options
      if cmd == "export"
        first = args.shift.to_s
        raise UsageError, "write the format first, as in suada export #{args.first} #{shell(first)}" if first.end_with?(".md") && EXPORTS.include?(args.first)

        format = first.downcase
        unless Plugins::NAME.match?(format)
          raise UsageError, "choose an export format: #{EXPORTS.join(', ')}"
        end
        options[:export] = format
      end

      parser(cmd, options).parse!(args)
      if args.size > 1
        output = "\nwrite the output after -o, as in -o #{shell(args.fetch(1))}" if %w[build export migrate].include?(cmd) && !options.key?(:out)
        raise UsageError, "too many arguments for #{cmd}#{output}"
      end
      raise UsageError, "trace requires INPUT" if cmd == "trace" && args.empty?
      raise UsageError, "new requires NAME" if cmd == "new" && args.empty?
      raise UsageError, "explain requires a code, a lint rule or a component, such as SU0404, overflow or bars" if cmd == "explain" && args.empty?
      raise UsageError, "mcp takes --root DIRECTORY" if cmd == "mcp" && !args.empty?
      raise UsageError, "#{cmd} takes no arguments" if %w[doctor lsp].include?(cmd) && !args.empty?

      path = args.first || "deck.md"
      path = File.join(path, "deck.md") if COMMANDS.fetch(cmd).include?("[DECK]") && File.directory?(path)
      run(cmd, path, options, delegated)
    rescue BuildError => e
      e = with_deck_hint(e, path) if path && COMMANDS.fetch(cmd.to_s).include?("[DECK]")
      $stderr.puts diagnostic_output(e, options, color: !!color)
      1
    rescue UsageError, OptionParser::ParseError => e
      $stderr.puts e.message
      $stderr.puts "export #{options&.dig(:export)} does not support this option" if cmd == "export" && e.is_a?(OptionParser::InvalidOption) && usage(cmd).include?("[#{e.args.first}")
      $stderr.puts COMMANDS.key?(cmd) ? usage(cmd) : "run suada help to list the commands" unless e.is_a?(ToolError)
      2
    rescue Interrupt
      0
    rescue StandardError => e
      $stderr.puts e.full_message(highlight: false)
      $stderr.puts "Please report this error at https://github.com/ydah/suada/issues"
      3
    end

    def self.with_deck_hint(error, path)
      return error if error.kind != :source || error.file != File.expand_path(path) || File.exist?(path)

      BuildError.new(kind: :source, message: error.message, help: missing_deck(path), file: error.file)
    end

    def self.missing_deck(path)
      folder = File.dirname(path)
      decks = File.directory?(folder) ? Dir.children(folder).grep(/\A(?!readme\.|changelog\.).+\.md\z/i).sort : [] #: Array[String]
      name = File.basename(path)
      deck = decks.find { |file| File.basename(file, ".*") == name } || DidYouMean::SpellChecker.new(dictionary: decks).correct(name).first || (decks.first if decks.one?)
      return "did you mean '#{folder == "." ? deck : File.join(folder, deck)}'?" if deck

      decks.empty? ? "check the path, or run suada new talk to create a deck" : "name a Markdown file, such as #{decks.first}"
    end

    # Shellwords also escapes Japanese letters, which shells accept as they are.
    def self.shell(path) = Shellwords.escape(path).gsub(/\\([^[:ascii:]])/, '\1')

    def self.unknown(kind, name, choices) = "unknown #{kind}: #{name}\n#{synonym(name) || Hint.near(name, choices, "")}".strip

    def self.synonym(name)
      command = SYNONYMS.find { |_, names| names.include?(name) }&.first
      "did you mean 'suada #{command}'?" if command
    end

    def self.usage(cmd)
      if COMMANDS.key?(cmd)
        format = " [--format #{Diagnostics::FORMATS.join('|')}]" if DIAGNOSTIC_COMMANDS.include?(cmd)
        edition = " [--edition NAME]" if EDITION_COMMANDS.include?(cmd)
        return "Usage: suada #{cmd} #{COMMANDS.fetch(cmd)}#{edition}#{format}".rstrip
      end

      rows = SUMMARIES.map { |name, summary| "  #{name.ljust(SUMMARIES.keys.map(&:size).max.to_i)}  #{summary}" }
      ["Usage: suada COMMAND [options]", *rows, "", "Run suada help COMMAND to see its options."].join("\n")
    end

    def self.help(cmd)
      raise UsageError, unknown("command", cmd, COMMANDS.keys) if cmd && !COMMANDS.key?(cmd)

      puts usage(cmd)
      0
    end

    def self.parser(cmd, opts)
      OptionParser.new do |p|
        p.on("-o PATH", "--out PATH", "--output PATH") { |v| opts[:out] = v } if %w[build export trace migrate].include?(cmd)
        p.on("--edition NAME") { |v| opts[:edition] = v } if EDITION_COMMANDS.include?(cmd)
        if cmd == "compare"
          p.on("--left NAME") { |v| opts[:left] = v }
          p.on("--right NAME") { |v| opts[:right] = v }
        end
        if cmd == "trace"
          p.on("--key KEY") { |v| opts[:key] = v }
          p.on("--split N", Integer) { |v| opts[:split] = v }
          p.on("--range RANGE") { |v| opts[:range] = v }
          p.on("--map") { opts[:map] = true }
        end
        if cmd == "translations"
          p.on("--target FILE") { |v| opts[:target] = v }
          p.on("--update") { opts[:update] = true }
        end
        if cmd == "snippets"
          p.on("--check") { opts[:check] = true }
          p.on("--update") { opts[:update] = true }
        end
        if %w[rehearse present].include?(cmd)
          p.on("--remote") { opts[:remote] = true }
          p.on("--team") { opts[:team] = true }
          p.on("--follow-edition NAME") { |v| opts[:follow] = v }
          p.on("--route NAME") { |v| opts[:route] = v }
          p.on("--limit TIME") { |v| opts[:limit] = v }
          p.on("--from KEY") { |v| opts[:from] = v } if cmd == "rehearse"
          p.on("--record-run") { opts[:record_run] = true }
          p.on("--recoverable") { opts[:recoverable] = true }
          p.on("--resume ID") { |v| opts[:resume] = v }
        end
        if cmd == "preflight"
          p.on("--offline") { opts[:offline] = true }
          p.on("--visual FILE", "--report FILE") { |v| opts[:visual] = v }
          p.on("--reserve-bottom PX", Integer) { |v| opts[:reserve_bottom] = v }
        end
        if cmd == "export"
          kind = opts.fetch(:export)
          if kind == "bundle"
            p.on("--formats LIST", Array) { |v| opts[:formats] = v }
            p.on("--licenses FILE") { |v| opts[:licenses] = v }
          end
          if %w[pdf png webp pptx handout].include?(kind)
            p.on("--steps MODE", %w[last all keyframes]) { |v| opts[:steps] = v }
          end
          p.on("--slides LIST", Array) { |v| opts[:slides] = v } if %w[pdf png webp pptx handout video].include?(kind)
          p.on("--scale N", Integer) { |v| opts[:scale] = v } if %w[png webp pptx video].include?(kind)
          if kind == "pptx"
            p.on("--editable") { opts[:editable] = true }
            p.on("--mixed") { opts[:mixed] = true }
            p.on("--report FILE") { |v| opts[:report] = v }
          end
          p.on("--notes") { opts[:notes] = true } if %w[pdf pptx handout].include?(kind)
          if kind == "video"
            p.on("--audio FILE") { |v| opts[:audio] = v }
            p.on("--captions FILE") { |v| opts[:captions] = v }
            p.on("--chapters") { opts[:chapters] = true }
            p.on("--run ID") { |v| opts[:run] = v }
            p.on("--fps N", Integer) { |v| opts[:fps] = v }
            p.on("--hold DURATION") do |v|
              raise UsageError, "--hold expects seconds (e.g. 1.5s)" unless /\A\d+(?:\.\d+)?s?\z/.match?(v)
              opts[:hold] = v.delete_suffix("s").to_f
            end
          end
        end
        if cmd == "build"
          p.on("--base-url URL") { |v| opts[:base_url] = v }
          p.on("--reader") { opts[:reader] = true }
          p.on("--watch") { opts[:watch] = true }
          p.on("--single-file FILE") do |v|
            raise OptionParser::MissingArgument if v.start_with?("-")

            opts[:single_file] = v
          end
          p.on("--manifest-version VERSION", %w[2 3]) { |v| opts[:manifest_version] = v.to_i }
        end
        if DIAGNOSTIC_COMMANDS.include?(cmd)
          p.on("--format FORMAT", Diagnostics::FORMATS) { |format| opts[:format] = format }
        end
        p.on("--editor NAME", %w[vscode cursor zed idea]) { |name| opts[:editor] = name } if cmd == "preview"
        p.on("--theme THEME") { |v| opts[:theme] = v } if cmd == "new"
        if cmd == "layouts"
          p.on("--explain KEY") { |v| opts[:explain] = v }
          p.on("--snapshot") { opts[:snapshot] = true }
          p.on("--diff") { opts[:diff] = true }
        end
        p.on("--root DIRECTORY") { |v| opts[:root] = v } if cmd == "mcp"
        p.on("--dir DIR") { |v| opts[:dir] = v } if cmd == "publish"
        p.on("--screen SIZE") { |v| opts[:screen] = v } if cmd == "preflight"
        if cmd == "migrate"
          p.on("--from TOOL", %w[marp slidev quarto]) { |v| opts[:from] = v }
          p.on("--dry-run") { opts[:dry_run] = true }
          p.on("--download") { opts[:download] = true }
          p.on("--notes MODE", %w[legacy step]) { |mode| opts[:notes_mode] = mode }
        end
        if %w[preview present rehearse].include?(cmd)
          p.on("--port N", Integer) do |port|
            raise UsageError, "port must be between 0 and 65535" unless port.between?(0, 65_535)

            opts[:port] = port
          end
          p.on("--no-open") { opts[:open] = false }
        end
      end
    end

    def self.run(cmd, path, opts, delegated)
      case cmd
      when "compare"
        require_relative "delivery"
        raise UsageError, "choose --left and --right editions" unless opts[:left] && opts[:right]
        puts JSON.pretty_generate(Delivery.compare(Suada.compile(path, edition: opts[:left]), Suada.compile(path, edition: opts[:right])))
      when "trace"
        require_relative "trace"
        raise UsageError, "trace requires --key KEY and -o FILE" unless opts[:out] && opts[:key]
        Trace.write(path, key: opts.fetch(:key), out: opts.fetch(:out), split: opts[:split], range: opts[:range], map: opts[:map] ? $stdout : nil)
      when "translations"
        require_relative "translations"
        target = opts.fetch(:target) { raise UsageError, "translations requires --target FILE" }
        return Translations.compare(Suada.compile(path), Suada.compile(target), update: !!opts[:update]) ? 0 : 1
      when "plugin-test"
        require_relative "plugin_test"
        report = PluginTest.run(Suada.compile(path, edition: opts[:edition]))
        puts JSON.pretty_generate(report)
        return report.fetch(:checks).values.all? ? 0 : 1
      when "snippets"
        require_relative "snippets"
        raise UsageError, "choose --check or --update" if !!opts[:check] == !!opts[:update]
        return Snippets.check(Suada.compile(path, edition: opts[:edition]), update: !!opts[:update]) ? 0 : 1
      when "new"
        Scaffold.create(path, theme: opts.fetch(:theme))
        puts "created #{path.chomp("/")}/", "next: suada preview #{shell(path)}"
      when "lsp"
        require_relative "lsp"
        return LSP.new.run
      when "check"
        errors = Suada.diagnostics(path, edition: opts[:edition], warnings: true).map { |error| with_deck_hint(error, path) }
        format = opts.fetch(:format, "human")
        $stderr.puts Diagnostics.report(errors, format:) if !errors.empty? || %w[json sarif].include?(format)
        return errors.any? { |error| error.severity == "error" } ? 1 : 0
      when "explain"
        if Components::STYLES.values.flatten.include?(path.downcase)
          puts Components.help(path.downcase).to_s.strip
          return 0
        end
        code = Lint::RULES.dig(path, 0) || path.upcase.sub(/\A(?=\d)/, "SU")
        explanation = Diagnostics::EXPLANATIONS.fetch(code) { raise UsageError, unknown("code, rule or component", path, Diagnostics::EXPLANATIONS.keys + Lint::RULES.keys + Components::STYLES.values.flatten) }
        puts "#{code}\n#{explanation}"
      when "mcp"
        require_relative "mcp"
        MCP.new(opts.fetch(:root, Dir.pwd)).run
      when "doctor"
        doctor
      when "model"
        puts Suada.model(path, edition: opts[:edition]).to_json
      when "migrate"
        require_relative "migration"
        raise UsageError, "choose --dry-run or --download" if opts[:dry_run] && opts[:download]

        left_out = Migration.left_out(Source.read(path).text) if opts[:from]
        text = Migration.run(path, dry_run: !!opts[:dry_run], notes: opts[:notes_mode], from: opts[:from], out: opts[:out], download: !!opts[:download]) do |saved, failed|
          failed.each { |url, reason| warn "warning: could not download #{url}: #{reason}" }
          puts "#{saved.size} #{saved.size == 1 ? 'image' : 'images'} from the Web in images/"
        end
        if opts[:dry_run]
          print(text)
        else
          target = opts[:out] || path
          puts "migrated #{opts[:out] ? "#{path} → #{target}" : path}"
          puts "left out: #{left_out.join(', ')}. Put your own styles in css/local.css" if left_out&.any?
          puts "next: suada check #{shell(target)}, then suada lint #{shell(target)}" if opts[:from]
        end
      when "build" then return build(path, opts)
      when "layouts" then return layouts(path, opts)
      when "preview", "present", "rehearse"
        mode = cmd.to_sym #: Server::mode
        Server.run(path, mode:, port: opts[:port], open_browser: opts[:open], editor: opts[:editor],
                   remote: opts.fetch(:remote, false), edition: opts[:edition],
                   **opts.slice(:route, :limit, :from, :record_run, :recoverable, :resume, :team, :follow))
      when "publish"
        raise UsageError, "publish requires -- COMMAND" if delegated.empty?

        return Publisher.run(Suada.compile(path, edition: opts[:edition]), opts.fetch(:dir), delegated)
      when "export" then return export(path, opts)
      when "lint", "preflight" then return inspect_deck(cmd, path, opts)
      else raise UsageError, "invalid arguments for #{cmd}"
      end
      0
    end

    def self.build(path, opts)
      file = opts[:single_file]
      manifest_version = opts.fetch(:manifest_version, 2)
      raise UsageError, "choose either -o DIR or --single-file FILE" if file && opts[:out]

      raise UsageError, "--base-url requires directory output" if file && opts[:base_url]
      compiler = Pipeline::Session.new(path, edition: opts[:edition])
      compile_once = lambda do
        deck = compiler.compile
        warn_unselected(deck)
        if file
          Emitter::Static.single_file(deck, file, manifest_version:, reader: !!opts[:reader])
          puts "built #{slides(deck.slides.size)} → #{file}"
        else
          result = Emitter::Distribution.write(deck, out: opts.fetch(:out, "dist"), manifest_version:, reader: !!opts[:reader], record: true, base_url: opts[:base_url])
          puts "built #{slides(result.slide_count)} → #{result.out_dir}/"
        end
        deck.inputs
      end
      if opts[:watch]
        formatter = ->(error) { diagnostic_output(error, opts, color: false) }
        Watcher.watch(path, format_error: formatter, &compile_once)
      else
        compile_once.call
      end
      0
    end

    def self.layouts(path, opts)
      choices = [opts[:explain], opts[:snapshot], opts[:diff]].compact
      raise UsageError, "choose one of --explain, --snapshot, and --diff" if choices.size > 1

      deck = Suada.compile(path, edition: opts[:edition])
      return layout_snapshot(deck, write: !!opts[:snapshot]) if opts[:snapshot] || opts[:diff]

      if (key = opts[:explain])
        matches = deck.traces.select { |position, _| position == key || position.start_with?("#{key}/") }
        raise UsageError, "unknown slide or step: #{key}" if matches.empty?

        matches.each { |position, trace| puts "#{position}\n#{trace}" }
      else
        deck.layouts.each do |layout|
          puts layout.name
          layout.slots.each_value { |s| puts "  #{s.name}  #{s.accepts_label}  #{s.arity}" }
        end
      end
      0
    end

    def self.export(path, opts)
      kind = opts.fetch(:export)
      out = opts.fetch(:out) { raise UsageError, "export #{kind} requires -o PATH#{", such as -o #{PATHS.fetch(kind)}" if PATHS.key?(kind)}#{"\n#{[synonym(kind) || Hint.near(kind, EXPORTS, '').strip, "The built-in formats are #{EXPORTS.join(', ')}"].reject(&:empty?).join(' ')}" unless EXPORTS.include?(kind)}" }
      reject_extension(kind, out)
      deck = Suada.compile(path, edition: opts[:edition])
      warn_unselected(deck)
      deck.plugins.ensure_support!(kind) unless kind == "bundle"
      raise UsageError, "public editions cannot include --notes" if opts[:notes] && deck.purpose == "public"
      if File.file?(out) && deck.inputs.any? { |file| File.identical?(out, file) }
        raise UsageError, "export output would overwrite a deck input: #{out}"
      end
      keep_other_file(out, { "pdf" => "%PDF", "pptx" => "PK" }[kind], PATHS[kind])
      keep_other_file(opts[:report], "{", "report.json") if opts[:report]
      raise UsageError, "choose --slides or --run, not both" if opts[:slides] && opts[:run]
      deck = deck.pick(opts[:slides]) if opts[:slides]
      notes = !!opts[:notes]
      case kind
      when "bundle"
        require_relative "delivery"
        formats = opts.fetch(:formats, Delivery::FORMATS)
        formats.each { |format| deck.plugins.ensure_support!(format == "html" ? "single-file" : format) }
        Delivery.bundle(deck, out, formats, licenses: opts[:licenses])
      when "pdf" then BrowserOutput.pdf(deck, path, out, steps: opts.fetch(:steps, "last"), notes:)
      when "png", "webp" then BrowserOutput.images(deck, path, out, steps: opts.fetch(:steps, "last"), format: kind, scale: opts.fetch(:scale, 1))
      when "pptx"
        require_relative "pptx"
        Pptx.write(deck, path, out, steps: opts.fetch(:steps, "all"), notes:, editable: opts.fetch(:editable, false), mixed: !!opts[:mixed], report: opts[:report],
                    scale: opts.fetch(:scale, 1))
      when "handout" then BrowserOutput.handout(deck, path, out, steps: opts.fetch(:steps, "last"), notes:)
      when "video"
        require_relative "video_export"
        VideoExport.write(deck, path, out, fps: opts.fetch(:fps, 30), hold: opts.fetch(:hold, 1.5), run: opts[:run],
                          audio: opts[:audio], captions: opts[:captions], chapters: !!opts[:chapters], scale: opts.fetch(:scale, 1))
      else
        backends = deck.plugins.hooks.fetch(:backend)
        raise UsageError, unknown("export format", kind, EXPORTS + backends.keys) unless backends.key?(kind)
        deck.plugins.run(:backend, kind, { rendered: deck, model: Model.from_rendered(deck), out:, options: opts })
        return 0
      end
      puts "exported #{slides(deck.slides.size)} → #{out.chomp("/")}#{"/" if File.directory?(out)}"
      0
    rescue SystemCallError => e
      raise BuildError.new(kind: :asset, message: Hint.system(e), file: opts[:out], help: "choose a writable output path")
    end

    # A PDF named talk.pptx would not open. Handout and video check their own extensions.
    def self.reject_extension(kind, out)
      extension = File.extname(out).downcase
      owner = EXTENSIONS[extension]
      return if !owner || %w[handout video].include?(kind) || !PATHS.key?(kind) || File.directory?(out)
      return if owner == kind && %w[pdf pptx].include?(kind)

      problem = %w[png webp].include?(kind) ? "export #{kind} writes a directory of images" : "export #{kind} does not write a #{extension} file"
      raise UsageError, "#{problem}\nuse a path such as -o #{PATHS.fetch(kind)}#{", or run suada export #{owner}" unless owner == kind}"
    end

    # With -o talk.md, the export would replace a manuscript that is not the exported deck.
    def self.keep_other_file(path, start, example)
      return if !start || !example || File.extname(path).downcase == File.extname(example) || !File.size?(path) || !File.file?(path)
      return if File.binread(path, start.bytesize) == start

      raise UsageError, "output is an existing file of another kind: #{path}\nuse a path such as #{example}"
    end

    def self.slides(count) = "#{count} #{count == 1 ? 'slide' : 'slides'}"

    def self.warn_unselected(deck)
      $stderr.puts "No --edition selected. Output includes all non-draft slides." if deck.project.configured && !deck.edition
    end

    def self.inspect_deck(cmd, path, opts)
      deck = Pipeline::Session.new(path, preview: true, edition: opts[:edition]).compile
      findings = if cmd == "lint"
                   Lint.run(deck, path)
                 else
                   Preflight.run(deck, path, screen: opts[:screen], offline: !!opts[:offline], visual: opts[:visual],
                                 reserve_bottom: opts.fetch(:reserve_bottom, 0))
                 end
      format = opts.fetch(:format, "human")
      $stderr.puts Diagnostics.report(findings, format:) if !findings.empty? || %w[json sarif].include?(format)
      if cmd == "preflight" && format == "human"
        manifest = Manifest.for(deck)
        puts "Canvas: #{manifest[:canvasWidth]}x#{manifest[:canvasHeight]}"
      end
      findings.any? { |finding| finding.severity == "error" } ? 1 : 0
    end

    def self.diagnostic_output(error, options, color:)
      errors = error.is_a?(BuildErrors) ? error.errors : [error]
      Diagnostics.report(errors, format: options&.[](:format) || "human", color:)
    end

    def self.doctor
      puts "Ruby #{RUBY_VERSION} (#{RUBY_PLATFORM})"
      chrome = chrome_path
      version = probe(chrome, "--version") if chrome
      ferrum = gem_version("ferrum")
      puts "ferrum: #{ferrum || 'not found. To lint or export, run gem install ferrum'}"
      puts "Chrome: #{version || (ferrum || chrome ? 'not found. Install Chrome or Chromium, or set BROWSER_PATH to its program file' : 'unknown. Suada needs ferrum to look for it')}"
      puts "rubyzip: #{gem_version("rubyzip", "zip") || 'not found. To export PowerPoint, run gem install rubyzip'}"
      ffmpeg = probe("ffmpeg", "-version")
      puts "ffmpeg: #{ffmpeg&.lines&.first&.strip || 'not found. Install it to export video'}"
      fonts = probe("fc-list", ":", "family")
      puts "Fonts: #{fonts ? "#{fonts.lines.uniq.size} families reported by fontconfig" : 'fontconfig not available'}"
    end

    def self.gem_version(name, feature = name)
      require feature
      spec = Gem.loaded_specs[name] #: Gem::Specification?
      spec&.version&.to_s
    rescue LoadError
      nil
    end

    def self.chrome_path
      return ENV["BROWSER_PATH"] if ENV["BROWSER_PATH"]

      require "ferrum"
      Ferrum::Browser::Options::Chrome.options.detect_path
    rescue LoadError
      nil
    end

    def self.probe(command, *args)
      output, status = Open3.capture2e(command, *args)
      output.strip if status.success?
    rescue SystemCallError
      nil
    end

    def self.layout_snapshot(deck, write:)
      dir = File.join(File.dirname(deck.path), ".suada")
      raise UsageError, "snapshot directory is a symbolic link: #{dir}" if File.symlink?(dir)

      file = File.join(dir, "dispatch.json")
      raise UsageError, "snapshot is a symbolic link: #{file}" if File.symlink?(file)

      placements = {} #: Hash[String, String]
      deck.slides.each do |slide|
        slide.steps.each { |step| placements["#{slide.key}/#{step.number}"] = step.layout }
      end
      if write
        Dir.mkdir(dir, 0o700) unless File.directory?(dir)
        Tempfile.create("dispatch", dir) do |temp|
          temp.write(JSON.pretty_generate(version: 1, layouts: placements) + "\n")
          temp.close
          File.rename(temp.path, file)
        end
        puts "wrote #{file}"
        return 0
      end
      previous = JSON.parse(File.read(file)) #: Object
      unless previous.is_a?(Hash) && previous["version"] == 1 && previous["layouts"].is_a?(Hash)
        raise UsageError, "invalid layout snapshot: #{file}"
      end

      old = previous.fetch("layouts") #: Hash[String, String]
      changed = (old.keys | placements.keys).select { |key| old[key] != placements[key] }
      changed.each { |key| puts "#{key}: #{old[key] || '(none)'} -> #{placements[key] || '(none)'}" }
      changed.empty? ? 0 : 1
    rescue Errno::ENOENT
      raise UsageError, "no layout snapshot to compare with\nrun suada layouts --snapshot first"
    rescue SystemCallError, JSON::ParserError => e
      raise UsageError, "cannot use layout snapshot: #{e.message}"
    end
    private_class_method :build, :layouts, :export, :inspect_deck, :diagnostic_output, :doctor, :chrome_path, :probe, :layout_snapshot, :unknown
  end
end
