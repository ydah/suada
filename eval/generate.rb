# frozen_string_literal: true

require "open3"
require "tmpdir"
require_relative "../lib/suada"
require_relative "parser-repair/check"

abort "usage: ruby eval/generate.rb -- GENERATOR [ARG ...]" unless ARGV.shift == "--" && !ARGV.empty?
command, *args = ARGV
generate = lambda do |payload|
  output, error, status = Open3.capture3([command, command], *args, stdin_data: JSON.generate(payload))
  abort "generator failed (#{status.exitstatus}): #{error}" unless status.success?
  abort "generator returned empty output" if output.strip.empty?
  output
end

prompt_file = ENV.fetch("SUADA_EVAL_PROMPTS", File.join(__dir__, "prompts.json"))
prompts = JSON.parse(File.read(prompt_file))
syntax = File.read(File.expand_path("../docs/syntax.md", __dir__))
cases = prompts.map do |id, prompt|
  Dir.mktmpdir("suada-eval-") do |dir|
    path = File.join(dir, "deck.md")
    request = { prompt:, syntax:, output: "Return only the complete contents of deck.md." }
    source = generate.call(request.merge(phase: "generate"))
    File.write(path, source)
    initial = Suada.diagnostics(path)
    final = initial
    unless initial.empty?
      feedback = JSON.parse(Suada::Diagnostics.json(initial, base_dir: dir)).fetch("diagnostics")
      File.write(path, generate.call(request.merge(phase: "repair", deck: source, diagnostics: feedback)))
      final = Suada.diagnostics(path)
    end
    row = { id:, initial_pass: initial.empty?, final_pass: final.empty?,
            initial_codes: initial.map(&:code), final_codes: final.map(&:code) }
    if ParserRepair::PROMPTS[id] == prompt
      row.merge!(ParserRepair.check(id, path)) if final.empty?
      row[:content_pass] = row[:public_pass] = false unless final.empty?
    end
    row
  end
end
report = { version: 1, suada_version: Suada::VERSION, cases: }
%i[initial_pass final_pass content_pass public_pass visual_pass].each do |check|
  evaluated = cases.select { |row| row.key?(check) }
  next if evaluated.empty?

  report["#{check}_rate"] = evaluated.count { |row| row.fetch(check) }.fdiv(evaluated.size)
end
puts JSON.pretty_generate(report)
exit(cases.all? { |row| %i[final_pass content_pass public_pass visual_pass].all? { |check| row.fetch(check, true) } } ? 0 : 1)
