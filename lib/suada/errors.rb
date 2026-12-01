# frozen_string_literal: true

module Suada
  class Error < StandardError; end
  class UsageError < Error; end

  class BuildError < Error
    attr_reader :kind, :help, :file, :line, :slide_number, :slide_key

    def initialize(kind:, message:, help:, file: nil, line: nil, slide_number: nil, slide_key: nil)
      super(message)
      @kind = kind
      @help = help
      @file = file
      @line = line
      @slide_number = slide_number
      @slide_key = slide_key
    end

    def with_slide(number, key)
      self.class.new(kind:, message:, help:, file:, line:, slide_number: number, slide_key: key)
    end
  end
end
