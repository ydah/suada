# frozen_string_literal: true

require "open3"
require "json"

RSpec.describe "generation evaluation" do
  it "detects compiling repairs with a missing AST branch or published speaker text" do
    folder = File.expand_path("../../eval/parser-repair", __dir__)
    generator = <<~'CODE'
      require "json"
      payload = JSON.parse(STDIN.read)
      folder = ARGV.fetch(0)
      id = JSON.parse(File.read(File.join(folder, "prompts.json"))).key(payload.fetch("prompt"))
      file = payload["phase"] == "repair" ? "after.md" : "before.md"
      text = File.read(File.join(folder, id, file))
      text.sub!("Multiply(3, 4)", "3") if id == "precedence"
      text << "\nAsk the audience which condition owns the else.\n" if id == "dangling-else"
      print text
    CODE
    env = { "SUADA_EVAL_PROMPTS" => File.join(folder, "prompts.json"), "SUADA_EVAL_VISUAL" => nil }
    output, error, status = Open3.capture3(env, RbConfig.ruby, File.join(folder, "../generate.rb"),
                                         "--", RbConfig.ruby, "-e", generator, folder)
    expect(status.exitstatus).to eq(1), error
    result = JSON.parse(output)
    expect(result).to include("final_pass_rate" => 1.0, "content_pass_rate" => 0.75, "public_pass_rate" => 0.75)
    cases = result.fetch("cases").to_h { |row| [row["id"], row] }
    expect(cases.fetch("precedence")).to include("content_pass" => false, "public_pass" => true)
    expect(cases.fetch("dangling-else")).to include("content_pass" => true, "public_pass" => false)
  end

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
