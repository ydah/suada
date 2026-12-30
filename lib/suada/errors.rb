# frozen_string_literal: true

module Suada
  class Error < StandardError; end
  class UsageError < Error; end

  # The command is right but a program or gem that it needs is missing or fails, so the CLI leaves out the usage.
  class ToolError < UsageError
    def self.gems(task, *names)
      new("#{task} needs the #{names.join(' and ')} #{names.one? ? 'gem' : 'gems'}\nrun gem install #{names.join(' ')}, or add #{names.one? ? 'it' : 'them'} to your Gemfile if you use Bundler")
    end
  end

  module Hint
    def self.near(name, choices, help)
      match = DidYouMean::SpellChecker.new(dictionary: choices).correct(name.to_s).first
      match ? "did you mean '#{match}'? #{help}" : help
    end

    def self.transition(name, choices) = name == "none" ? "did you mean 'cut'? use one of: #{choices.join(', ')}" : near(name, choices, "use one of: #{choices.join(', ')}")

    # Ruby appends its C function and an absolute path. A diagnostic already names the file.
    def self.system(error) = SystemCallError.new(nil, error.errno).message
  end

  Span = Data.define(:file, :line, :column, :end_line, :end_column)
  Diagnostic = Data.define(:code, :severity, :span, :message, :help, :related, :fixes,
                           :slide_number, :slide_key, :step_number)

  class BuildError < Error
    CODES = {
      source: "SU0100", frontmatter: "SU0101", parse: "SU0200", layout: "SU0300",
      dispatch: "SU0400", accepts: "SU0404", arity: "SU0405", residual: "SU0406",
      motion: "SU0500", theme: "SU0600", asset: "SU0700", lint: "SU0800", publish: "SU0900", plugin: "SU1000"
    }.freeze

    attr_reader :kind, :diagnostic

    def initialize(kind:, message:, help:, code: CODES.fetch(kind, "SU0000"), severity: "error", file: nil, line: nil, slide_number: nil,
                   slide_key: nil, step_number: nil, related: [], fixes: [])
      super(message)
      @kind = kind
      span = Span.new(file:, line:, column: nil, end_line: nil, end_column: nil)
      @diagnostic = Diagnostic.new(code:, severity:, span:, message:, help:, related: related.freeze, fixes: fixes.freeze,
                                   slide_number:, slide_key:, step_number:)
    end

    def self.for_frame(frame, path, kind, line, message, help)
      new(kind:, file: path, line:, message:, help:, slide_key: frame.source.key,
          slide_number: frame.source.number, step_number: frame.step.number)
    end

    def self.plugin(file, line, message)
      new(kind: :plugin, file:, line:, message:, help: "check the plugin name, installation and project permissions")
    end

    def code = diagnostic.code
    def severity = diagnostic.severity
    def file = diagnostic.span.file
    def line = diagnostic.span.line
    def help = diagnostic.help
    def slide_number = diagnostic.slide_number
    def slide_key = diagnostic.slide_key
    def step_number = diagnostic.step_number

    def with_slide(number, key, step = step_number)
      self.class.new(kind:, code:, severity:, message:, help:, file:, line:, slide_number: number, slide_key: key, step_number: step,
                     related: diagnostic.related, fixes: diagnostic.fixes)
    end
  end

  class UnknownLayout < BuildError
    # What other tools call these layouts.
    SYNONYMS = { "columns" => %w[two-columns two-cols two-column 2-columns split], "center" => %w[title cover section lead intro end], "untitled" => %w[blank empty none full], "default" => %w[normal content] }.freeze

    def initialize(name, choices, path, slide, step)
      @name = name
      known = SYNONYMS.find { |choice, names| choices.include?(choice) && names.include?(name) }&.first
      @near = known ? [known] : DidYouMean::SpellChecker.new(dictionary: choices).correct(name)
      @near = choices if @near.empty? && choices.one?
      @step_override = !!step.attrs[:layout]
      super(kind: :dispatch, code: "SU0401", file: path, line: @step_override ? step.line : slide.settings.fetch(:line),
            slide_number: slide.number, slide_key: slide.key, step_number: step.number, message: "unknown layout '#{name}'",
            help: "#{"did you mean '#{@near.first}'? " unless @near.empty?}choose one of: #{choices.join(', ')}")
    end

    def locate(lines)
      index = (line || 1) - 1
      if @step_override
        index -= 1 while index.positive? && (index == line.to_i - 1 || lines.fetch(index).strip.empty?)
        pattern = /(?:\{|\s)layout=["']?(#{Regexp.escape(@name)})(?=["'}\s])/
      else
        pattern = /"layout"\s*:\s*"(#{Regexp.escape(@name)})"/
      end
      match = pattern.match(lines.fetch(index, ""))
      return unless match
      span = Span.new(file:, line: index + 1, column: (match.begin(1) || raise) + 1, end_line: index + 1, end_column: (match.end(1) || raise) + 1)
      fixes = @near.take(3).map { |name| { title: "Use layout '#{name}'", edits: [{ span: span.to_h, text: name }] } }
      @diagnostic = diagnostic.with(span:, fixes:)
    end
  end

  class BuildErrors < BuildError
    attr_reader :errors

    def initialize(errors)
      first = errors.fetch(0)
      @errors = errors.freeze
      super(kind: first.kind, code: first.code, message: first.message, help: first.help, file: first.file,
            line: first.line, slide_number: first.slide_number, slide_key: first.slide_key, step_number: first.step_number,
            related: first.diagnostic.related, fixes: first.diagnostic.fixes)
    end
  end
end
