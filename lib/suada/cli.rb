# frozen_string_literal: true

require "optparse"
require "open3"
require "tempfile"
require_relative "scaffold"
require_relative "publisher"
require_relative "browser_output"
require_relative "preflight"
require_relative "server"

module Suada
  module CLI
    COMMANDS = {
      "build" => "[DECK] [-o DIR | --single-file FILE] [--watch] [--manifest-version 2|3]", "check" => "[DECK]", "layouts" => "[DECK] [--explain KEY[/STEP] | --snapshot | --diff]",
      "new" => "NAME [--theme light|dark|talk]", "preview" => "[DECK] [--port N] [--no-open] [--editor NAME]",
      "present" => "[DECK] [--port N] [--no-open] [--remote]", "export" => "pdf|png|webp|pptx|handout|video [DECK] -o PATH [--steps last|all] [--notes] [--editable] [--fps N] [--hold 1.5s]",
      "lint" => "[DECK]", "preflight" => "[DECK] [--screen WIDTHxHEIGHT]", "publish" => "[DECK] [--dir DIR] -- COMMAND [ARG...]",
      "lsp" => "", "mcp" => "[--root DIRECTORY]", "doctor" => "", "explain" => "CODE", "model" => "[DECK]",
      "migrate" => "[DECK] [--dry-run] [--notes legacy|step]", "version" => "", "help" => "[COMMAND]"
    }.freeze
    DIAGNOSTIC_COMMANDS = %w[build check layouts present export lint preflight publish model migrate].freeze

    def self.start(argv)
      args = argv.dup
      separator = args.index("--")
      delegated = [] #: Array[String]
      delegated = args.slice!(separator..).to_a.drop(1) if separator
      no_color = args.delete("--no-color")
      color = $stderr.tty? && !ENV.key?("NO_COLOR") && !no_color
      cmd = args.shift
      return help(args.shift) if [nil, "help", "-h", "--help"].include?(cmd)
      return help(cmd) if args.include?("--help") || args.include?("-h")
      return puts(VERSION) || 0 if %w[version --version -v].include?(cmd) && args.empty?

      raise UsageError, "unknown command: #{cmd}" unless COMMANDS.key?(cmd)
      raise UsageError, "-- COMMAND is only supported by publish" if !delegated.empty? && cmd != "publish"

      options = { theme: "light", dir: "dist", port: 0, open: true } #: options
      if cmd == "export"
        format = args.shift
        unless format && Plugins::NAME.match?(format)
          raise UsageError, "choose an export format: pdf, png, webp, pptx, handout, or video"
        end
        options[:export] = format
      end

      parser(cmd, options).parse!(args)
      raise UsageError, "too many arguments for #{cmd}" if args.size > 1
      raise UsageError, "new requires NAME" if cmd == "new" && args.empty?
      raise UsageError, "explain requires a diagnostic code" if cmd == "explain" && args.empty?
      raise UsageError, "mcp takes --root DIRECTORY" if cmd == "mcp" && !args.empty?
      raise UsageError, "#{cmd} takes no arguments" if %w[doctor lsp].include?(cmd) && !args.empty?

      run(cmd, args.first || "deck.md", options, delegated)
    rescue BuildError => e
      warn diagnostic_output(e, options, color: !!color)
      1
    rescue UsageError, OptionParser::ParseError => e
      warn e.message
      warn usage(cmd)
      2
    rescue Interrupt
      0
    rescue StandardError => e
      warn e.full_message(highlight: false)
      warn "Please report this error at https://github.com/ydah/suada/issues"
      3
    end

    def self.usage(cmd)
      if COMMANDS.key?(cmd)
        format = " [--format #{Diagnostics::FORMATS.join('|')}]" if DIAGNOSTIC_COMMANDS.include?(cmd)
        return "Usage: suada #{cmd} #{COMMANDS.fetch(cmd)}#{format}".rstrip
      end

      "Usage: suada COMMAND [options]\n" + COMMANDS.map { |name, args| "  suada #{name} #{args}".rstrip }.join("\n")
    end

    def self.help(cmd)
      raise UsageError, "unknown command: #{cmd}" if cmd && !COMMANDS.key?(cmd)

      puts usage(cmd)
      0
    end

    def self.parser(cmd, opts)
      OptionParser.new do |p|
        p.on("-o PATH", "--out PATH") { |v| opts[:out] = v } if %w[build export].include?(cmd)
        if cmd == "export"
          kind = opts.fetch(:export)
          p.on("--steps MODE", %w[last all]) { |v| opts[:steps] = v } if %w[pdf png webp pptx].include?(kind)
          p.on("--editable") { opts[:editable] = true } if kind == "pptx"
          p.on("--notes") { opts[:notes] = true } if %w[pdf pptx handout].include?(kind)
          if kind == "video"
            p.on("--fps N", Integer) { |v| opts[:fps] = v }
            p.on("--hold DURATION") do |v|
              raise UsageError, "--hold expects seconds (e.g. 1.5s)" unless /\A\d+(?:\.\d+)?s?\z/.match?(v)
              opts[:hold] = v.delete_suffix("s").to_f
            end
          end
        end
        if cmd == "build"
          p.on("--watch") { opts[:watch] = true }
          p.on("--single-file FILE") { |v| opts[:single_file] = v }
          p.on("--manifest-version VERSION", %w[2 3]) { |v| opts[:manifest_version] = v.to_i }
        end
        if DIAGNOSTIC_COMMANDS.include?(cmd)
          p.on("--format FORMAT", Diagnostics::FORMATS) { |format| opts[:format] = format }
        end
        p.on("--remote") { opts[:remote] = true } if cmd == "present"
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
          p.on("--dry-run") { opts[:dry_run] = true }
          p.on("--notes MODE", %w[legacy step]) { |mode| opts[:notes_mode] = mode }
        end
        if %w[preview present].include?(cmd)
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
      when "new" then Scaffold.create(path, theme: opts.fetch(:theme))
      when "lsp"
        require_relative "lsp"
        return LSP.new.run
      when "check"
        errors = Suada.diagnostics(path)
        format = opts.fetch(:format, "human")
        warn Diagnostics.report(errors, format:) if !errors.empty? || %w[json sarif].include?(format)
        return errors.empty? ? 0 : 1
      when "explain"
        explanation = Diagnostics::EXPLANATIONS.fetch(path) { raise UsageError, "unknown diagnostic code: #{path}" }
        puts "#{path}\n#{explanation}"
      when "mcp"
        require_relative "mcp"
        MCP.new(opts.fetch(:root, Dir.pwd)).run
      when "doctor"
        doctor
      when "model"
        puts Suada.model(path).to_json
      when "migrate"
        require_relative "migration"
        text = Migration.run(path, dry_run: !!opts[:dry_run], notes: opts[:notes_mode])
        opts[:dry_run] ? print(text) : puts("migrated #{path}")
      when "build" then return build(path, opts)
      when "layouts" then return layouts(path, opts)
      when "preview", "present"
        Server.run(path, mode: cmd == "preview" ? :preview : :present, port: opts[:port], open_browser: opts[:open], editor: opts[:editor], remote: opts.fetch(:remote, false))
      when "publish"
        raise UsageError, "publish requires -- COMMAND" if delegated.empty?

        return Publisher.run(Suada.compile(path), opts.fetch(:dir), delegated)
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

      compiler = Pipeline::Session.new(path)
      compile_once = lambda do
        deck = compiler.compile
        if file
          Emitter::Static.single_file(deck, file, manifest_version:)
          puts "built #{deck.slides.size} slides → #{file}"
        else
          result = Emitter::Distribution.write(deck, out: opts.fetch(:out, "dist"), manifest_version:)
          puts "built #{result.slide_count} slides → #{result.out_dir}/"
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

      deck = Suada.compile(path)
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
      out = opts.fetch(:out) { raise UsageError, "export #{kind} requires -o PATH" }
      deck = Suada.compile(path)
      if File.file?(out) && deck.inputs.any? { |file| File.identical?(out, file) }
        raise UsageError, "export output would overwrite a deck input: #{out}"
      end
      notes = !!opts[:notes]
      case kind
      when "pdf" then BrowserOutput.pdf(deck, path, out, steps: opts.fetch(:steps, "last"), notes:)
      when "png", "webp" then BrowserOutput.images(deck, path, out, steps: opts.fetch(:steps, "last"), format: kind)
      when "pptx"
        require_relative "pptx"
        Pptx.write(deck, path, out, steps: opts.fetch(:steps, "all"), notes:, editable: opts.fetch(:editable, false))
      when "handout" then BrowserOutput.handout(deck, path, out, notes:)
      when "video"
        require_relative "video_export"
        VideoExport.write(deck, path, out, fps: opts.fetch(:fps, 30), hold: opts.fetch(:hold, 1.5))
      else
        raise UsageError, "unknown export format '#{kind}'" unless deck.plugins.hooks.fetch(:backend).key?(kind)
        deck.plugins.run(:backend, kind, { rendered: deck, model: Model.from_rendered(deck), out:, options: opts })
      end
      0
    end

    def self.inspect_deck(cmd, path, opts)
      deck = Pipeline::Session.new(path, preview: true).compile
      findings = cmd == "lint" ? Lint.run(deck, path) : Preflight.run(deck, path, screen: opts[:screen])
      format = opts.fetch(:format, "human")
      warn Diagnostics.report(findings, format:) if !findings.empty? || %w[json sarif].include?(format)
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
      puts "Chrome: #{version || 'not found'}"
      ffmpeg = probe("ffmpeg", "-version")
      puts "ffmpeg: #{ffmpeg&.lines&.first&.strip || 'not found'}"
      fonts = probe("fc-list", ":", "family")
      puts "Fonts: #{fonts ? "#{fonts.lines.uniq.size} families reported by fontconfig" : 'fontconfig not available'}"
    end

    def self.chrome_path
      require "ferrum"
      ENV["BROWSER_PATH"] || Ferrum::Browser::Options::Chrome.options.detect_path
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
    rescue SystemCallError, JSON::ParserError => e
      raise UsageError, "cannot use layout snapshot: #{e.message}"
    end
    private_class_method :build, :layouts, :export, :inspect_deck, :diagnostic_output, :doctor, :chrome_path, :probe, :layout_snapshot
  end
end
