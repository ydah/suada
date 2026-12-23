# frozen_string_literal: true

require "digest"
require "json"
require "tmpdir"

count = Integer(ENV.fetch("SUADA_BENCH_SLIDES", "300"))
runs = Integer(ENV.fetch("SUADA_BENCH_RUNS", "5"))
budget = Float(ENV.fetch("SUADA_BENCH_BUDGET_MS", "700"))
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

  text = File.read(deck)
  require File.expand_path("../../lib/suada", __dir__)
  session = Suada::Pipeline::Session.new(deck, preview: true)
  session.compile
  # A garbage collection cycle spans several edits. Too few samples measure its phase instead of the compiler.
  warm_runs = runs * 6
  warm = warm_runs.times.map do |i|
    changed = text.sub("alpha 0", "edited #{i}" + (i.even? ? "\n  continuation" : ""))
    File.write(deck, changed)
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    updated = session.compile
    elapsed = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - start) * 1000
    abort "incorrect warm result" unless updated.slides.size == count && updated.slides.first.html.include?("edited #{i}")
    elapsed
  end.sort
  warm_median = (warm[(warm_runs - 1) / 2] + warm[warm_runs / 2]) / 2
  puts "warm: one edited slide, median #{warm_median.round(1)} ms (#{warm.first.round(1)}–#{warm.last.round(1)} ms, n=#{warm_runs})"
  File.write(deck, text)

  code = <<~'RUBY'
    require "digest"
    require "json"
    require File.join(ARGV.fetch(0), "suada")
    Rouge # Load the lexers before timing the compiler.
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    deck = Suada.compile(ARGV.fetch(1))
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    abort "incorrect number of slides" unless deck.slides.size == Integer(ARGV.fetch(2))
    puts JSON.generate(ms: elapsed * 1000, digest: Digest::SHA256.hexdigest(Marshal.dump(deck.slides.map(&:html))))
  RUBY
  roots = { "current" => File.expand_path("../../lib", __dir__) }
  roots["baseline"] = File.expand_path(ARGV.fetch(0)) unless ARGV.empty?
  values = roots.transform_values { [] }
  runs.times do |i|
    order = i.even? ? roots.to_a : roots.to_a.reverse
    order.each do |name, lib|
      args = [RbConfig.ruby, "-W0", "-e", code, lib, deck, count.to_s]
      out = IO.popen(args, &:read)
      abort "#{name} compilation failed" unless $?.success?

      values.fetch(name) << JSON.parse(out)
    end
  end
  medians = values.to_h do |name, rows|
    times = rows.map { |row| row.fetch("ms") }.sort
    hashes = rows.map { |row| row.fetch("digest") }.uniq
    abort "#{name} produced inconsistent HTML" unless hashes.one?

    median = (times[(runs - 1) / 2] + times[runs / 2]) / 2
    puts "#{name}: #{count} slides, median #{median.round(1)} ms (#{times.first.round(1)}–#{times.last.round(1)} ms, n=#{runs}), HTML #{hashes.first}"
    [name, median]
  end
  # Judge after both measurements, so a slow machine can be told from a slow compiler.
  abort "warm compile exceeded budget" if warm_median > Float(ENV.fetch("SUADA_BENCH_WARM_BUDGET_MS", "50"))
  current = medians.fetch("current")
  abort "compile exceeded #{budget} ms" if current > budget
  baseline = medians["baseline"]
  abort "compile became at least 20% slower" if baseline && current >= 1.2 * baseline
end
