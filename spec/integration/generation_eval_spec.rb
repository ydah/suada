# frozen_string_literal: true

require "open3"
require "json"

RSpec.describe "generation evaluation" do
  it "counts initial and repaired decks separately using a local generator" do
    generator = <<~'CODE'
      require "json"
      request = JSON.parse(STDIN.read)
      if request["phase"] == "repair"
        abort "missing feedback" unless request["diagnostics"].first.fetch("code") == "SU0210" && request.fetch("deck").include?("<b>")
        puts "# Fixed"
      else
        puts "# Talk\n\nRaw <b>html</b>"
      end
    CODE
    stdout, stderr, status = Open3.capture3(RbConfig.ruby, File.expand_path("../../eval/generate.rb", __dir__),
                                            "--", RbConfig.ruby, "-e", generator)
    expect(status.exitstatus).to eq(0), stderr
    report = JSON.parse(stdout)
    expect(report.fetch("cases").size).to be >= 3
    expect(report).to include("initial_pass_rate" => 0.0, "final_pass_rate" => 1.0)
    expect(report.fetch("cases")).to all(include("initial_pass" => false, "final_pass" => true))
  end
end
