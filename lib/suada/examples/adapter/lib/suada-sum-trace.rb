# frozen_string_literal: true

require "json"

module SuadaSumTrace
  def self.parse(expression)
    match = /\A\s*(\d+)\s*\+\s*(\d+)\s*\z/.match(expression) || raise(ArgumentError, "expected N + N")
    a, b = match.captures
    tokens = { "n1" => a, "op" => "+", "n2" => b, "e1" => "E(#{a})", "e2" => "E(#{a}+#{b})", "end" => "$" }
    input = %w[n1 op n2 end]
    stack = [] #: Array[String]
    frames = [] #: Array[Hash[String, String | Array[String]]]
    record = lambda do |id, action|
      frames << { "id" => id, "stack" => stack.dup, "input" => input.dup, "action" => action }
    end
    record.call("start", "最初の数値を見る")
    stack << (input.shift || raise)
    record.call("shift-one", "#{a} を shift")
    stack[-1] = "e1"
    record.call("reduce-one", "E → N で reduce")
    stack << (input.shift || raise)
    record.call("shift-plus", "+ を shift")
    stack << (input.shift || raise)
    record.call("shift-two", "#{b} を shift")
    raise "invalid reduction" unless stack.pop(3) == %w[e1 op n2]
    stack << "e2"
    record.call("reduce-sum", "E → E + N で reduce")
    { "version" => "suada.trace/1", "title" => "#{a} + #{b} をどう読むか", "tokens" => tokens, "frames" => frames }
  end
end

puts JSON.pretty_generate(SuadaSumTrace.parse(ARGV.fetch(0))) if $PROGRAM_NAME == __FILE__
