# frozen_string_literal: true

module Suada
  class Error < StandardError; end
  class UsageError < Error; end

  Span = Data.define(:file, :line, :column, :end_line, :end_column)
  Diagnostic = Data.define(:code, :severity, :span, :message, :help, :related, :fixes,
                           :slide_number, :slide_key, :step_number)

  class BuildError < Error
    CODES = {
      source: "SU0100", frontmatter: "SU0101", parse: "SU0200", layout: "SU0300",
      dispatch: "SU0400", accepts: "SU0404", arity: "SU0405", residual: "SU0406",
      motion: "SU0500", theme: "SU0600", asset: "SU0700", lint: "SU0800", publish: "SU0900"
    }.freeze

    attr_reader :kind, :diagnostic

    def initialize(kind:, message:, help:, code: CODES.fetch(kind, "SU0000"), severity: "error", file: nil, line: nil, slide_number: nil,
                   slide_key: nil, step_number: nil)
      super(message)
      @kind = kind
      span = Span.new(file:, line:, column: nil, end_line: nil, end_column: nil)
      related = [] #: Array[Span]
      fixes = [] #: Array[untyped]
      @diagnostic = Diagnostic.new(code:, severity:, span:, message:, help:, related: related.freeze, fixes: fixes.freeze,
                                   slide_number:, slide_key:, step_number:)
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
      self.class.new(kind:, code:, severity:, message:, help:, file:, line:, slide_number: number, slide_key: key, step_number: step)
    end
  end

  class BuildErrors < BuildError
    attr_reader :errors

    def initialize(errors)
      first = errors.fetch(0)
      @errors = errors.freeze
      super(kind: first.kind, code: first.code, message: first.message, help: first.help, file: first.file,
            line: first.line, slide_number: first.slide_number, slide_key: first.slide_key, step_number: first.step_number)
    end
  end
end
