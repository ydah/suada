# frozen_string_literal: true

require "suada"

if ENV["SUADA_BROWSER_TEST"] == "1"
  require "ferrum"

  # Chrome can take two more seconds to stop on Linux. Let it stop while the next example runs.
  Ferrum::Browser.prepend(Module.new { def quit(wait: false) = super })
end

RSpec.configure do |config|
  # Enable flags like --only-failures and --next-failure
  config.example_status_persistence_file_path = ".rspec_status"

  # Disable RSpec exposing methods globally on `Module` and `main`
  config.disable_monkey_patching!

  config.expect_with :rspec do |c|
    c.syntax = :expect
  end
end
