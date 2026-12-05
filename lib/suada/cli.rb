# frozen_string_literal: true

require "optparse"
require_relative "scaffold"
require_relative "publisher"
require_relative "browser_output"
require_relative "server"

module Suada
  module CLI
    COMMANDS = {
      "build" => "[DECK] [-o DIR] [--watch]", "layouts" => "[DECK] [--explain KEY[/STEP]]",
      "new" => "NAME [--theme light|dark]", "preview" => "[DECK] [--port N] [--no-open]",
      "present" => "[DECK] [--port N] [--no-open]", "export" => "pdf [DECK] -o FILE [--steps last|all]",
      "lint" => "[DECK]", "publish" => "[DECK] [--dir DIR] -- COMMAND [ARG...]",
      "version" => "", "help" => "[COMMAND]"
    }.freeze
    DIAGNOSTIC_COMMANDS = %w[build layouts present export lint publish].freeze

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
        format = " [--format human|json]" if DIAGNOSTIC_COMMANDS.include?(cmd)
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
          p.on("--format FORMAT", %w[human json]) { |format| opts[:format] = format }
        end
        p.on("--theme THEME") { |v| opts[:theme] = v } if cmd == "new"
        p.on("--explain KEY") { |v| opts[:explain] = v } if cmd == "layouts"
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
      when "build"
        build = lambda do
          deck = Suada.compile(path)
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
        deck = Suada.compile(path)
        if (key = opts[:explain])
          matches = deck.traces.select { |position, _| position == key || position.start_with?("#{key}/") }
          raise UsageError, "unknown slide or step: #{key}" if matches.empty?

          matches.each { |position, trace| puts "#{position}\n#{trace}" }
        else
          deck.layouts.each do |layout|
            puts layout.name
            layout.slots.each_value { |s| puts "  #{s.name}  #{s.accepts}  #{s.arity}" }
          end
        end
      when "preview", "present" then Server.run(path, mode: cmd == "preview" ? :preview : :present, port: opts[:port], open_browser: opts[:open])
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
      return Diagnostics.json([error]) if options&.[](:format) == "json"

      Diagnostics.format(error, color:)
    end
    private_class_method :diagnostic_output
  end
end
