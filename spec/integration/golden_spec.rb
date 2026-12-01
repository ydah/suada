# frozen_string_literal: true

require "tmpdir"
require_relative "../support/golden"

RSpec.describe "compiled presentations" do
  include Golden

  it "preserves each checked step and its manifest entry" do
    expect_deck_golden(File.expand_path("../fixtures/decks/steps", __dir__))
  end
end
