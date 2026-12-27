# frozen_string_literal: true

require "ferrum"

module Chrome
  # Chrome sometimes hangs while it starts. Waiting longer does not help, but a second start does.
  def self.start(**options)
    attempts ||= 0
    Ferrum::Browser.new(**options)
  rescue Ferrum::ProcessTimeoutError
    (attempts += 1) < 2 ? retry : raise
  end
end
