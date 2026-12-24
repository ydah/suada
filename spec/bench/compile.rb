# frozen_string_literal: true

require "digest"
require "json"
require "tmpdir"

count = Integer(ENV.fetch("SUADA_BENCH_SLIDES", "300"))
runs = Integer(ENV.fetch("SUADA_BENCH_RUNS", "5"))
budget = Float(ENV.fetch("SUADA_BENCH_BUDGET_MS", "700"))
edit_budget = Float(ENV.fetch("SUADA_BENCH_WARM_BUDGET_MS", "50"))
abort "expected a positive slide count, run count, and budget" unless count.positive? && runs.positive? && budget.positive?

Dir.mktmpdir("suada-bench") do |dir|
  deck = File.join(dir, "deck.md")
  File.open(deck, "w") do |file|
    count.times do |i|
      file.puts "\n---\n\n" if i.positive?
      case i % 3
      when 0
        file.puts "# List #{i}\n\n- alpha #{i}\n- beta\n\n+++ {carry}\n\n- alpha #{i}\n- beta\n- gamma\n\n+++ {carry}\n\nA [result]{k=r#{i}} paragraph."
      when 1
        file.puts "# Code #{i}\n\n```ruby {glyphs k=c#{i} mark-a='1 + 2'}\nx = 1 + 2\nputs x * #{i}\n```\n\n" \
                  "+++ {carry}\n\n```ruby {glyphs k=c#{i}}\nx = 3\nputs x * #{i}\n```"
      else
        file.puts "# Text #{i}\n\nParagraph #{i}.\n\n> Quotation #{i}"
      end
    end
  end

  code = <<~'RUBY'
    require "digest"
    require "json"
    lib, deck, count, edits = ARGV
    require File.join(lib, "suada")
    Rouge # Load the lexers before timing the compiler.
    # CPU time leaves out the time that other programs on the machine take.
    time = lambda do |&work|
      start = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
      result = work.call
      [(Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - start) * 1000, result]
    end
    full, compiled = time.call { Suada.compile(deck) }
    abort "incorrect number of slides" unless compiled.slides.size == Integer(count)

    text = File.read(deck)
    session = Suada::Pipeline::Session.new(deck, preview: true)
    session.compile
    # A garbage collection cycle spans several edits. Too few samples measure its phase instead of the compiler.
    edited = Array.new(Integer(edits)) do |i|
      File.write(deck, text.sub("alpha 0", "edited #{i}" + (i.even? ? "\n  continuation" : "")))
      ms, updated = time.call { session.compile }
      abort "incorrect warm result" unless updated.slides.size == Integer(count) && updated.slides.first.html.include?("edited #{i}")
      ms
    end
    File.write(deck, text)
    puts JSON.generate(full:, edited:, digest: Digest::SHA256.hexdigest(Marshal.dump(compiled.slides.map(&:html))))
  RUBY
  roots = { "current" => File.expand_path("../../lib", __dir__) }
  roots["baseline"] = File.expand_path(ARGV.fetch(0)) unless ARGV.empty?
  rows = roots.transform_values { [] }
  runs.times do |i|
    order = i.even? ? roots.to_a : roots.to_a.reverse
    order.each do |name, lib|
      out = IO.popen([RbConfig.ruby, "-W0", "-e", code, lib, deck, count.to_s, "12"], &:read)
      abort "#{name} compilation failed" unless $?.success?

      rows.fetch(name) << JSON.parse(out)
    end
  end
  medians = rows.to_h do |name, results|
    hashes = results.map { |row| row.fetch("digest") }.uniq
    abort "#{name} produced inconsistent HTML" unless hashes.one?

    puts "#{name}: #{count} slides, HTML #{hashes.first}"
    times = { "full compile" => results.map { |row| row.fetch("full") }, "one edited slide" => results.flat_map { |row| row.fetch("edited") } }
    [name, times.to_h do |label, values|
      sorted = values.sort
      median = (sorted[(sorted.size - 1) / 2] + sorted[sorted.size / 2]) / 2
      puts "  #{label}: median #{median.round(1)} ms CPU (#{sorted.first.round(1)}–#{sorted.last.round(1)} ms, n=#{sorted.size})"
      [label, median]
    end]
  end
  # Machines differ in speed, so a baseline measured on the same machine replaces the fixed budgets.
  limits = medians["baseline"]&.transform_values { |ms| ms * 1.2 } || { "full compile" => budget, "one edited slide" => edit_budget }
  slow = medians.fetch("current").select { |label, ms| ms > limits.fetch(label) }
  abort slow.map { |label, _| "#{label} exceeded #{limits.fetch(label).round(1)} ms" }.join("\n") if slow.any?
end
