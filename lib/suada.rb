# frozen_string_literal: true

require_relative "suada/version"
require_relative "suada/parser"
require_relative "suada/diagnostics"
require_relative "suada/pipeline"
require_relative "suada/manifest"
require_relative "suada/model"
require_relative "suada/emitter/distribution"

module Suada
  def self.compile(path = "deck.md")
    Pipeline.compile(path)
  end

  def self.diagnostics(path = "deck.md")
    Pipeline::Session.new(path).compile
    []
  rescue BuildErrors => error
    error.errors
  end

  def self.build(path = "deck.md", out: "dist")
    Emitter::Distribution.write(compile(path), out: out)
  end
end
