# frozen_string_literal: true

module Suada
  # Draws each row of a table as one bar with a part for each number.
  module StackedBars
    # The widths in em that a number can need. The style sheet hides a number in a part that is narrower.
    ROOM = [2, 3, 4, 6, 9].freeze

    module_function

    def render(table, numbers, before, after)
      heads = table.css("thead th").drop(1).map { |cell| cell.text.strip }
      rows = table.css("tbody tr").to_a
      labels = table.css("tbody td:first-child").map { |cell| cell.text.strip }
      parts = numbers.each_slice(heads.size).to_a
      totals = parts.map { |row| row.sum(0.0) { |_, value| value } }
      largest = totals.max.to_f
      percent = after.match?(/[%％]/)
      digits = numbers.map { |text, _| text[/\.(\d+)/, 1].to_s.size }.max.to_i
      names = heads.each.with_index(1).map { |head, index| %(<span data-series="#{index}">#{CGI.escapeHTML(head)}</span>) }
      bars = rows.each_with_index.map do |row, position|
        # The total has the unit, which would hide more numbers inside the bars.
        spans = parts.fetch(position).each.with_index(1).map { |(text, value), index| segment(percent ? text + after : text, index, LineChart.share(value, largest)) if value.positive? }
        # The percentages of a bar add up to 100, which says nothing new.
        sum = %(<span class="suada-total">#{CGI.escapeHTML(LineChart.amount(totals.fetch(position), digits, before, after))}</span>) unless percent
        %(<div#{' aria-current="step"' if row.key?("aria-current")}><span class="suada-row-name">#{CGI.escapeHTML(labels.fetch(position))}</span><div class="suada-parts">#{spans.join}</div>#{sum}</div>)
      end
      %(<div class="suada-stacks" aria-hidden="true"><p>#{names.join}</p>#{bars.join}</div>)
    end

    def segment(text, series, share)
      room = ROOM.find { |em| LineChart.width(text) + 0.2 <= em }
      number = %(<span data-room="#{room}">#{CGI.escapeHTML(text)}</span>) if room
      %(<span data-series="#{series}" style="width: #{share}%">#{number}</span>)
    end
  end
end
