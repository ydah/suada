# frozen_string_literal: true

require "optparse"
require "open3"
require "tempfile"
require_relative "scaffold"
require_relative "publisher"
require_relative "browser_output"
require_relative "server"

module Suada
  module CLI
    COMMANDS = {
      "build" => "[DECK] [-o DIR] [--watch]", "check" => "[DECK]", "layouts" => "[DECK] [--explain KEY[/STEP] | --snapshot | --diff]",
      "new" => "NAME [--theme light|dark|talk]", "preview" => "[DECK] [--port N] [--no-open] [--editor NAME]",
      "present" => "[DECK] [--port N] [--no-open]", "export" => "pdf [DECK] -o FILE [--steps last|all]",
      "lint" => "[DECK]", "publish" => "[DECK] [--dir DIR] -- COMMAND [ARG...]",
      "doctor" => "", "explain" => "CODE", "version" => "", "help" => "[COMMAND]"
    }.freeze
    DIAGNOSTIC_COMMANDS = %w[build check layouts present export lint publish].freeze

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
      raise UsageError, "expected 'export pdf'" if cmd == "export" && args.shift != "pdf"

      parser(cmd, options).parse!(args)
      raise UsageError, "too many arguments for #{cmd}" if args.size > 1
      raise UsageError, "new requires NAME" if cmd == "new" && args.empty?
      raise UsageError, "explain requires a diagnostic code" if cmd == "explain" && args.empty?
      raise UsageError, "doctor takes no arguments" if cmd == "doctor" && !args.empty?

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
        p.on("--steps MODE", %w[last all]) { |v| opts[:steps] = v } if cmd == "export"
        p.on("--watch") { opts[:watch] = true } if cmd == "build"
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
        p.on("--dir DIR") { |v| opts[:dir] = v } if cmd == "publish"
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
      when "check"
        errors = Suada.diagnostics(path)
        format = opts.fetch(:format, "human")
        warn Diagnostics.report(errors, format:) if !errors.empty? || %w[json sarif].include?(format)
        return errors.empty? ? 0 : 1
      when "explain"
        explanation = Diagnostics::EXPLANATIONS.fetch(path) { raise UsageError, "unknown diagnostic code: #{path}" }
        puts "#{path}\n#{explanation}"
      when "doctor"
        doctor
      when "build"
        compiler = Pipeline::Session.new(path)
        build = lambda do
          deck = compiler.compile
          result = Emitter::Distribution.write(deck, out: opts.fetch(:out, "dist"))
          puts "built #{result.slide_count} slides → #{result.out_dir}/"
          deck
        end
        if opts[:watch]
          formatter = ->(error) { diagnostic_output(error, opts, color: false) }
          Watcher.watch(path, format_error: formatter, &build)
        else
          build.call
        end
      when "layouts"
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
      when "preview", "present"
        Server.run(path, mode: cmd == "preview" ? :preview : :present, port: opts[:port], open_browser: opts[:open], editor: opts[:editor])
      when "publish"
        raise UsageError, "publish requires -- COMMAND" if delegated.empty?

        return Publisher.run(Suada.compile(path), opts.fetch(:dir), delegated)
      when "export"
        out = opts.fetch(:out) { raise UsageError, "export pdf requires -o FILE" }
        BrowserOutput.pdf(Suada.compile(path), path, out, steps: opts.fetch(:steps, "last"))
      when "lint"
        warnings = BrowserOutput.lint(Suada.compile(path), path)
        warnings.each { |warning| warn warning }
        return warnings.empty? ? 0 : 1
      else raise UsageError, "invalid arguments for #{cmd}"
      end
      0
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
    private_class_method :diagnostic_output, :doctor, :chrome_path, :probe, :layout_snapshot
  end
end
