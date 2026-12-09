# frozen_string_literal: true

require "suada"
require "tmpdir"

seed = Integer(ENV.fetch("SUADA_FUZZ_SEED", Random.new_seed.to_s))
cases = Integer(ENV.fetch("SUADA_FUZZ_CASES", "10000"))
random = Random.new(seed)
parts = [
  "# Title", "paragraph", "", "---", "+++", "+++ {carry}", "+++ {auto=0}",
  "::: {slot=body}", "::: {call=target}", ":::", "<!-- note -->", '<!-- {"key":"slide"} -->',
  "<!-- {unclosed -->", "*em*", "**strong**", "[text]{k=item}", "[a [b]](local)",
  "![image](local.png)", "- list", "> quote", "| a | b |", "|---|---|",
  "```ruby {glyphs}", "```", "puts '🧑🏽‍💻'", "e\u0301", "🇯🇵", "<b>raw</b>",
  "time: 1m", "breaks: true", "lang: ja", "x: !unknown value", "---\r\n",
  "\u0000", "\uFEFF", "＆", "`code`", "[^1]: footnote"
].freeze

warn "Fuzzing #{cases} decks with seed #{seed}"
Dir.mktmpdir("suada-fuzz") do |dir|
  path = File.join(dir, "deck.md")
  cases.times do |index|
    lines = Array.new(random.rand(1..24)) { parts.sample(random:) }
    lines.unshift("# Talk", "") if random.rand(2).zero?
    deck = lines.join(random.rand(8).zero? ? "\r\n" : "\n")
    deck = deck.b + "\xFF".b if random.rand(50).zero?
    File.binwrite(path, deck)
    Suada::Deck::Parsed.parse(Suada::Source.read(path))
  rescue Suada::BuildError
    next
  rescue StandardError
    warn "Reproduce with SUADA_FUZZ_SEED=#{seed} SUADA_FUZZ_CASES=#{index + 1}"
    warn "Input #{deck.dump}"
    raise
  end
end
puts "#{cases} parser cases passed"
