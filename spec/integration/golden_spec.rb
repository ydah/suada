# frozen_string_literal: true

require "tmpdir"
require_relative "../support/golden"

RSpec.describe "compiled presentations" do
  include Golden

  %w[steps motion theme content math].each do |name|
    it "preserves each step and manifest entry of #{name}" do
      expect_deck_golden(File.expand_path("../fixtures/decks/#{name}", __dir__))
    end
  end
end
