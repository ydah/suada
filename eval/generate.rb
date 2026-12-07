# frozen_string_literal: true

require "open3"
require "tmpdir"
require_relative "../lib/suada"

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
    { id:, initial_pass: initial.empty?, final_pass: final.empty?,
      initial_codes: initial.map(&:code), final_codes: final.map(&:code) }
  end
end
initial_rate = cases.count { |row| row.fetch(:initial_pass) }.fdiv(cases.size)
final_rate = cases.count { |row| row.fetch(:final_pass) }.fdiv(cases.size)
puts JSON.pretty_generate(version: 1, suada_version: Suada::VERSION, cases:, initial_pass_rate: initial_rate, final_pass_rate: final_rate)
exit(cases.all? { |row| row.fetch(:final_pass) } ? 0 : 1)
