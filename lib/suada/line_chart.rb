# frozen_string_literal: true

module Suada
  # Draws the columns of a table as lines. Positions are percentages, so that the chart fits a slide or a column.
  module LineChart
    SERIES = 4
    # The chart chooses the labels to show for each of these widths in em. The style sheet picks one of them.
    WIDTHS = [36, 24, 14, 7].freeze
    # The height of a name next to the plot, and of each of its lines when it is longer than the space there, in percent.
    NAME = 14
    LINE = 10

    module_function

    def render(table)
      heads = table.css("thead th").drop(1).map { |cell| cell.text.strip }
      rows = table.css("tbody tr").map { |row| row.css("td").map { |cell| cell.text.strip } }
      yield "use 2 to #{SERIES + 1} columns: labels, then up to #{SERIES} lines" unless heads.size.between?(1, SERIES)
      yield "include at least two data rows" if rows.size < 2
      yield "give each row a label and each line a name" if [*heads, *rows.map { |row| row.fetch(0) }].any?(&:empty?)
      cells = rows.flat_map { |row| row.drop(1) }
      yield "give each line at least one number" if cells.each_slice(heads.size).to_a.transpose.any? { |column| column.all?(&:empty?) }
      shown = cells.reject(&:empty?)
      texts, before, after = StandardComponents.split_unit(shown) { |help| yield help }
      numbers = texts.zip(shown).map do |text, cell|
        number(text) { yield "use decimal values such as 12, 1,200, 0.5, -3 or 30%, or leave a cell empty, instead of '#{cell.to_s[0, 30]}'" }
      end
      ticks = scale(numbers.min.to_f, numbers.max.to_f)
      low, high = ticks.first.to_f, ticks.last.to_f
      left = numbers.map { |value| share(value - low, high - low) }.each
      heights = cells.map { |cell| left.next unless cell.empty? }.each_slice(heads.size).to_a.transpose
      ends = heights.map(&:last)
      # The name of a line that stops early would stand alone at the edge.
      edges = ends.zip(heads).map do |y, head|
        half = [NAME, Flowchart::Groups.wrap(head.to_s, 9.5) * LINE].max.to_i / 2
        [y.to_f - half, y.to_f + half]
      end.sort.flatten
      named = ends.all? && edges == edges.sort
      "#{legend(heads) unless named}#{plot(rows.map { |row| row.fetch(0) }, ticks.map { |tick| label(tick, ticks, before, after) }, heights, named ? heads : [])}"
    end

    def number(text)
      plain = StandardComponents.ungroup(text)
      yield unless /\A-?\d{1,15}(?:\.\d{1,9})?\z/.match?(plain)
      plain.to_f
    end

    # Round numbers that enclose the values. The axis starts at zero unless that would flatten the lines.
    def scale(low, high)
      flat = high - low <= [low.abs, high.abs].max * 1e-9
      low = [low, 0.0].min if low < high * 0.7 || flat
      high = [high, 0.0].max if low.negative?
      high = low + 1 if low == high
      rough = (high - low) / 4
      power = 10.0**Math.log10(rough).floor
      step = ([1, 2, 5, 10].find { |factor| factor * power >= rough * 0.999 } || 10) * power
      ((low / step).floor..(high / step).ceil).map { |index| (index * step).round(12).to_f }
    end

    def label(value, ticks, before, after)
      step = ticks.fetch(1) - ticks.fetch(0)
      amount(value, [-Math.log10(step * 1.001).floor, 0].max, before, after)
    end

    def amount(value, digits, before, after)
      whole, fraction = format("%.#{digits}f", value.abs).split(".")
      "#{'−' if value.negative?}#{before}#{[whole.to_s.gsub(/(?<=\d)(?=(?:\d{3})+\z)/, ','), fraction].compact.join('.')}#{after}"
    end

    def legend(heads)
      %(<p class="suada-line-names" aria-hidden="true">#{heads.map { |head| "<span>#{CGI.escapeHTML(head)}</span>" }.join}</p>)
    end

    def plot(labels, ticks, heights, names)
      last = labels.size - 1
      rows = ticks.each_with_index.map { |tick, index| [tick, share(index, ticks.size - 1)] } #: labels
      grid = rows.map { |_, y| "M0 #{(100 - y).round(3)}H100" }.join
      lines = heights.map do |values|
        points = values.each_with_index.map { |y, index| "#{share(index, last)} #{(100 - y).round(3)}" if y }
        # An empty cell leaves a gap. A number between two gaps has no line, so it needs its dot.
        runs = points.chunk_while { |a, b| a && b }.map(&:compact).reject(&:empty?)
        dots = labels.size <= 12 ? points.compact : [*runs.select(&:one?).flatten, points.compact.last].uniq
        # Safari stretches the round ends of a point without any length.
        %(<path d="#{runs.map { |run| "M#{run.join('L')}" }.join}"/><path class="suada-dots" d="#{dots.map { |point| "M#{point}h.01" }.join}"/>)
      end
      columns = labels.each_with_index.map { |text, index| [text, share(index, last)] } #: labels
      room = last * (labels.map { |text| width(text) }.max.to_f + 0.8)
      marks = columns.each_with_index.map do |(text, x), index|
        at = WIDTHS.select { |em| (index % (room / em).ceil).zero? }
        %(<span class="suada-x" data-at="#{at.join(' ')}" style="left: #{x}%">#{CGI.escapeHTML(text)}</span>) if at.any?
      end
      ends = names.each_with_index.map { |name, index| [name, heights.fetch(index).fetch(-1).to_f] } #: labels
      # Labels are centered on their points, so the first and the last one need room beside the chart.
      before = [*rows.map { |text, _| width(text) }, [(width(labels.fetch(0)) / 2) - 0.5, 9.0].min].max.to_f
      after = [*names.map { |name| width(name) }, *columns.map { |text, x| (width(text) / 2) - 0.8 - ((100 - x) * 0.01 * WIDTHS.min.to_f) }].max.to_f.clamp(0.0, 9.0)
      style = "--suada-left: #{before.round(2)}em; --suada-right: #{after.round(2)}em"
      <<~HTML.delete("\n")
        <div class="suada-plot" aria-hidden="true" style="#{style}">
        <svg viewBox="0 0 100 100" preserveAspectRatio="none"><path class="suada-grid" d="#{grid}"/>#{lines.map { |line| "<g>#{line}</g>" }.join}</svg>
        #{spans('suada-y', rows)}#{marks.join}#{spans('suada-end', ends)}
        </div>
      HTML
    end

    def spans(name, items)
      items.map { |text, y| %(<span class="#{name}" style="bottom: #{y}%">#{CGI.escapeHTML(text)}</span>) }.join
    end

    def share(part, whole) = (part * 100.0 / whole).round(3).to_f

    def width(text)
      narrow = text.count("\u0000-\u007F") - text.count("%")
      (narrow * 0.58) + (text.length - narrow)
    end
  end
end
