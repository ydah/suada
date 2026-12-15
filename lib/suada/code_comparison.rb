# frozen_string_literal: true

require_relative "motion/diff"

module Suada
  module CodeComparison
    STYLE = <<~CSS
      .suada-slide pre[data-compare] { white-space: pre; }
      pre[data-compare] .suada-code-line { display: inline-block; min-width: 100%; }
      pre[data-compare] .suada-code-line::before {
        content: attr(data-sign) " " attr(data-line-number); display: inline-block; min-width: 4ch;
        margin-right: 1ch; text-align: right; user-select: none;
      }
      pre[data-compare] [data-diff=add], pre[data-compare=after] [data-change] { background-color: #57b97755; }
      pre[data-compare] [data-diff=delete], pre[data-compare=before] [data-change] { background-color: #dc616655; }
      pre[data-compare] [data-diff=move] { background-color: #659dfa55; }
    CSS
    SIGNS = { "add" => "+", "delete" => "−", "move" => "↕", "replace" => "~" }.freeze
    module_function

    def apply(section, frame, path)
      blocks = section.css("pre[data-compare]").to_a
      return if blocks.empty?
      unless blocks.map { |node| node["data-compare"] }.sort == %w[after before]
        raise BuildError.for_frame(frame, path, :parse, frame.step.line, "expected a pair of code blocks to compare",
                                   "give one fence compare=before and one compare=after in a layout with two code slots")
      end
      sides = blocks.to_h { |pre| [pre["data-compare"], pre.css(".suada-code-line").to_a] }
      left = sides.fetch("before")
      right = sides.fetch("after")
      left_text = left.map(&:text)
      right_text = right.map(&:text)
      pairs = Motion::Diff.pairs(left_text, right_text)
      unique = left_text.tally.select { |_, n| n == 1 }.keys & right_text.tally.select { |_, n| n == 1 }.keys
      moves = (unique - pairs.map { |a, _b| left_text.fetch(a) }).to_set
      pairs << [left.size, right.size]
      i = j = 0
      pairs.each do |a, b|
        removed = left[i...a].to_a
        added = right[j...b].to_a
        annotate(removed, added, moves)
        gap(left[a], added.size - removed.size)
        gap(right[b], removed.size - added.size)
        i, j = a + 1, b + 1
      end
    end

    def gap(line, count)
      return unless line && count.positive?
      line["data-gap"] = count.to_s
      line["style"] = "margin-top:#{count}lh"
    end

    def annotate(removed, added, moves)
      old = removed.reject { |line| moves.include?(line.text) }
      new_lines = added.reject { |line| moves.include?(line.text) }
      ((removed - old) + (added - new_lines)).each { |line| mark(line, "move") }
      [old.length, new_lines.length].max.times do |index|
        a = old[index]
        b = new_lines[index]
        if a && b
          mark(a, "replace")
          mark(b, "replace")
          pairs = Motion::Diff.pairs(a.text.grapheme_clusters, b.text.grapheme_clusters)
          highlight(a, pairs.map(&:first).to_set)
          highlight(b, pairs.map(&:last).to_set)
        elsif a
          mark(a, "delete")
        elsif b
          mark(b, "add")
        end
      end
    end

    def mark(line, kind)
      line["data-diff"] = kind
      line["data-sign"] = SIGNS.fetch(kind)
    end

    def highlight(line, kept)
      line.css(".suada-g").each_with_index { |glyph, i| glyph["data-change"] = "" unless kept.include?(i) }
    end
  end
end
