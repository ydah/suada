# frozen_string_literal: true

# Loading every lexer takes longer than compiling a deck without code.
autoload :Rouge, "rouge"

require_relative "suada/version"
require_relative "suada/parser"
require_relative "suada/diagnostics"
require_relative "suada/pipeline"
require_relative "suada/manifest"
require_relative "suada/model"
require_relative "suada/emitter/distribution"

module Suada
  autoload :Lint, "#{__dir__}/suada/lint"

  def self.compile(path = "deck.md", edition: nil)
    Pipeline.compile(path, edition:)
  end

  def self.diagnostics(path = "deck.md", edition: nil, warnings: false)
    deck = Pipeline::Session.new(path, edition:).compile
    warnings ? Lint.static(deck) : []
  rescue BuildErrors => error
    error.errors
  end

  def self.build(path = "deck.md", out: "dist", edition: nil, reader: false)
    Emitter::Distribution.write(compile(path, edition:), out:, reader:, record: true)
  end
end
