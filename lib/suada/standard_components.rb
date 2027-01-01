# frozen_string_literal: true

require_relative "flowchart"
require_relative "line_chart"
require_relative "stacked_bars"

module Suada
  module StandardComponents
    NAMES = %w[compare metric timeline references hero transform pipeline steps chain exclusions code-wall
               layers checklist code-result quote bars line matrix branch shortcuts anatomy sequence waterfall breakdown agenda flowchart].freeze
    # A unit after a number, as in 30%, 120 ms or 1,200円.
    UNIT = /(?<=\d) ?[\p{L}%％°²³\/$€£¥￥]+\z/
    SELECTABLE = %w[pipeline steps chain layers branch matrix anatomy bars line breakdown sequence waterfall flowchart].freeze
    COLUMNS = {
      "sequence" => %w[from to message], "waterfall" => %w[task start duration], "breakdown" => %w[label number],
      "shortcuts" => %w[keys action], "anatomy" => %w[part caption]
    }.freeze

    def self.render(part, frame, path, rendered)
      invalid = lambda do |help|
        raise BuildError.for_frame(frame, path, :accepts, part.line, "invalid content for '#{part.name}'", help)
      end
      active = part.active
      if active && !SELECTABLE.include?(part.name)
        invalid.call("active is supported by #{SELECTABLE.join(', ')}")
      end

      kinds = part.children.map(&:kind)
      body = rendered.join
      case part.name
      when "compare"
        split = kinds.rindex(:heading)
        unless kinds.first == :heading && kinds.count(:heading) == 2 && split && split > 1 && split < kinds.size - 1
          invalid.call("give each column a heading followed by its content")
        end
        body = "<div>#{rendered.take(split).join}</div><div>#{rendered.drop(split).join}</div>"
      when "metric", "hero"
        return metrics(body, frame.share(part), &invalid) if part.name == "metric" && kinds == [:list]

        unless %i[heading paragraph].include?(kinds.first) && (kinds.one? || kinds.drop(1) == [:paragraph])
          invalid.call("write one heading or paragraph followed by an optional caption paragraph#{", or only a list of two to four values" if part.name == "metric"}")
        end
        size = metric_size(frame) if part.name == "metric"
        style = %( style="--suada-fit: #{size}px") if size
      when "references"
        invalid.call("write a list followed by an optional image") unless kinds == [:list] || kinds == %i[list image]
      when "transform"
        invalid.call("write three blocks for the input, operation and output") unless kinds.size == 3
        body = rendered.map { |html| "<div>#{html}</div>" }.join
      when "code-wall"
        invalid.call("write one code block followed by a short caption") unless kinds == %i[code paragraph]
      when "code-result"
        invalid.call("write two code blocks for the source and its output") unless kinds == %i[code code]
      when "bars", "line", "matrix", "shortcuts", "anatomy", "sequence", "waterfall", "breakdown"
        invalid.call("write one Markdown table") unless kinds == [:table]
        invalid.call("use variant=stacked, or remove variant to draw a bar for each number") unless [nil, "stacked"].include?(part.variant)
        body = render_table(part.name, active, body, stacked: !part.variant.nil?, &invalid)
      when "flowchart"
        invalid.call("write one Markdown table, followed by an optional list of groups") unless [[:table], %i[table list]].include?(kinds)
        table = Nokogiri::HTML5.fragment(rendered.fetch(0)).at_css("table") || raise
        groups = Nokogiri::HTML5.fragment(rendered.fetch(1)) if rendered.size > 1
        chart = Flowchart.render(table, part.variant, active, Flowchart::WIDTH * frame.share(part), groups, &invalid)
        # The boxes have the motion keys, and the table is there for screen readers.
        table.css("[data-k]").each { |node| node.remove_attribute("data-k") }
        body = chart + table.to_html + groups.to_s
      when "quote"
        unless kinds == [:blockquote] || kinds == %i[blockquote paragraph]
          invalid.call("write one block quote followed by an optional attribution paragraph")
        end
        credit = "<figcaption>#{rendered.last}</figcaption>" if rendered.size == 2
        body = "<figure>#{rendered.first}#{credit}</figure>"
      when "checklist"
        invalid.call("write a Markdown task list") unless kinds == [:list]
        list = Nokogiri::HTML5.fragment(body)
        list.css("li").each do |item|
          box = item.at_css('input[type="checkbox"][disabled]')
          label = item.text.strip
          if item.at_css("li") || !box || label.empty?
            invalid.call("start each item in a flat list with [x] or [ ] followed by a label")
          end
          box["aria-label"] = label
        end
        body = list.to_html
      when "agenda"
        invalid.call("leave the agenda empty, because it lists the sections of the deck") unless kinds.empty?
        body = "<ol data-agenda></ol>"
      when "exclusions"
        invalid.call("write one flat list of excluded choices") unless kinds == [:list]
        list = Nokogiri::HTML5.fragment(body)
        invalid.call("use a flat list") if list.at_css("li li")
        list.css("li").each do |item|
          strike = Nokogiri::XML::Node.new("del", item.document)
          item.children.each { |child| strike.add_child(child.remove) }
          item.add_child(strike)
        end
        body = list.to_html
      when "timeline", "pipeline", "steps", "chain", "layers", "branch"
        if part.name == "branch"
          invalid.call("write a question followed by a list of outcomes") unless kinds == %i[paragraph list]
        elsif kinds != [:list]
          invalid.call("write one Markdown list")
        end
        flat = %w[layers branch].include?(part.name)
        if active || flat
          list = Nokogiri::HTML5.fragment(body)
          if flat
            items = list.css("li")
            invalid.call("use a flat list of labels") if list.at_css("li li") || items.any? { |item| item.text.strip.empty? }
            invalid.call("give at least two outcomes") if part.name == "branch" && items.count < 2
          end
          if active
            current = current_item(list, active)
            invalid.call("set active to a unique label, motion key or item number starting at 1") unless current
            current["aria-current"] = "step"
            body = list.to_html
          end
        end
      end
      dates = date_width(body) if part.name == "timeline"
      style = %( style="--suada-date: #{dates}em") if dates
      row, half = row_widths(body) if part.name == "pipeline"
      style = %( style="--suada-row: #{row}em; --suada-half: #{half}em") if half
      %(<div class="suada-#{part.name}"#{style}>#{body}</div>)
    end

    # The width of all stages in one row, and of the longer row when two rows are as even as possible.
    def self.row_widths(body)
      stages = Nokogiri::HTML5.fragment(body).xpath("./*/li").map { |item| LineChart.width(item.text.strip) + 1.1 }
      return if stages.size < 4

      # The gap between two stages takes 1.9em.
      width = ->(row) { row.reduce(0.0) { |sum, stage| sum + stage } + (1.9 * (row.size - 1)) }
      half = (1...stages.size).map { |split| [width.call(stages.take(split)), width.call(stages.drop(split))].max || 0.0 }.min || 0.0
      # A row that just fits must stay, and a wide font needs room in the two rows.
      [(width.call(stages) * 0.95).round(2), (half * 1.1).round(2)]
    end

    # The room for the longest date, so that the texts behind the dates start at the same place, or nil if they do already.
    def self.date_width(body)
      dates = Nokogiri::HTML5.fragment(body).xpath("./*/li").map { |item| item.children.first }
      return unless dates.all? { |date| date&.name == "strong" }

      widths = dates.map { |date| (LineChart.width(date&.text.to_s) * 1.1).round(2) }.uniq
      widths.max if widths.size > 1 && widths.all? { |width| width <= 9 }
    end

    # The text in pixels at which the values in all columns of a slide fit on one line, or nil if they fit at any size of the themes.
    def self.metric_size(frame)
      shares = frame.shares
      sizes = frame.source.steps.flat_map(&:fragments).flat_map do |slot|
        next [] unless slot.is_a?(Fragment::SlotGroup)

        values = slot.children.filter_map { |part| part.children.first if part.is_a?(Fragment::Component) && part.name == "metric" }
        values.grep_v(Fragment::List).map { |value| value_size(Nokogiri::HTML5.fragment(value.html.to_s).text, 1120 * shares.fetch(slot.slot, 1.0)) }
      end
      common_size(sizes)
    end

    def self.metrics(body, share)
      list = Nokogiri::HTML5.fragment(body)
      items = list.xpath("./*/li").to_a
      yield "list two to four values" unless items.size.between?(2, 4)
      values = items.map { |item| item.children.first }
      yield "start each item with its value in bold, as in - **84%** of orders, without blank lines between the items" unless values.all? { |value| value&.name == "strong" }
      # The gaps between the values take 48px each in the default theme.
      room = ((1120 * share) - (50 * (items.size - 1))) / items.size
      size = common_size(values.map { |value| value_size(value&.text.to_s, room) })
      %(<div class="suada-metrics" style="--suada-values: #{items.size}#{"; --suada-fit: #{size}px" if size}">#{body}</div>)
    end

    def self.value_size(text, room)
      text = text.strip.tr("¥￥€£", "$")
      # Bold digits are wider than the average letter, and punctuation is narrower. The rest is room for a wide font.
      width = (LineChart.width(text) + (text.count("0-9") * 0.06) + (text.count("%") * 0.15) - (text.count(" .,") * 0.28)) * 1.15
      size = (room / [width, 1.0].max.to_f).floor
      # A sentence that needs small text reads better on several lines. A number must not break.
      size if size >= 52 || (!text.match?(/\s/) && text.scan(Parser::InlineSpans::WIDE).size < 5)
    end

    def self.common_size(sizes)
      size = sizes.compact.min
      size if size && size < 141
    end

    def self.render_table(name, active, body, stacked: false)
      table = Nokogiri::HTML5.fragment(body).at_css("table") || yield("write one Markdown table")
      rows = table.css("tbody tr").to_a
      columns = table.css("thead th").count
      yield "include at least two columns and one data row" if columns < 2 || rows.empty?
      if name == "line"
        chart = LineChart.render(table) { |help| yield help }
        chart = current_line(table, chart, active) { |help| yield help } if active
        return chart + table.to_html
      end

      if name == "sequence" && columns == 4
        mark_replies(table, rows) { |help| yield help }
        columns = 3
      end
      unless name == "matrix"
        if name == "bars"
          yield "use 2 to #{LineChart::SERIES + 1} columns: labels, then up to #{LineChart::SERIES} numbers" if columns > LineChart::SERIES + 1
        elsif columns != (names = COLUMNS.fetch(name)).size
          yield "use #{names.size} columns: #{names[0..-2].to_a.join(', ')} and #{names.last}"
        end
        yield "fill in each cell" if table.css("tbody td").any? { |cell| cell.text.strip.empty? }
      end
      if active
        unless /\A[1-9]\d*\z/.match?(active) && active.to_i <= rows.size
          yield "select a data row from 1 through #{rows.size}"
        end
        rows.fetch(active.to_i - 1)["aria-current"] = "step"
      end
      prefix = ""
      case name
      when "bars", "breakdown"
        cells = table.css("tbody td:not(:first-child)").to_a
        shown = cells.map { |cell| cell.text.strip }
        texts, before, after = split_unit(shown) { |help| yield help }
        values = texts.zip(shown).map do |text, cell|
          next decimal(text, cell.to_s) { |help| yield stacked && text.start_with?("-") ? "remove variant=stacked to show negative numbers such as #{cell}" : help } if stacked || name != "bars"

          size = decimal(text.delete_prefix("-"), cell.to_s) { |help| yield help.sub("nonnegative ", "") }
          text.start_with?("-") ? -size : size
        end
        if stacked
          yield "add another column of numbers to stack, or remove variant=stacked" if columns < 3
          prefix = StackedBars.render(table, values.each_with_index.map { |value, index| [texts.fetch(index), value] }, before, after)
        elsif name == "bars"
          least = [*values, 0.0].min.to_f
          range = [*values, 0.0].max.to_f - least
          cells.each_with_index do |cell, index|
            value = values.fetch(index)
            width = range.zero? ? 0 : (value.abs / range * 100).round(4)
            cell["style"] = "--suada-bar: #{width}%#{"; --suada-from: #{(([value, 0.0].min.to_f - least) / range * 100).round(4)}%" if least.negative?}"
          end
          names, styles = [], [] #: [Array[String], Array[String]]
          names, styles = ["suada-groups"], ["--suada-series: #{columns - 1}"] if columns > 2
          names, styles = [*names, "suada-signed"], [*styles, "--suada-zero: #{(-least / range * 100).round(4)}%"] if least.negative?
          table["class"], table["style"] = names.join(" "), styles.join("; ") if names.any?
        else
          total = values.sum
          yield "use a positive, finite total" unless total.positive? && total.finite?
          segments = values.zip(rows).map do |value, row|
            share = (value / total * 100).round(4)
            %(<i#{' aria-current="step"' if row&.key?("aria-current")} data-share="#{share}" style="--suada-share: #{share}%"></i>)
          end
          prefix = %(<div class="suada-strip" aria-hidden="true">#{segments.join}</div>)
        end
      when "sequence"
        prefix = sequence(table, rows) { yield "include at least two participants" }
      when "waterfall"
        waterfall(rows) { |help| yield help }
      when "shortcuts"
        rows.each do |row|
          keys = row.css("td:first-child code")
          if keys.none? || keys.any? { |key| key.text.strip.empty? }
            yield "wrap keys in backticks and describe the action in the second column"
          end
          keys.each { |key| key.name = "kbd" }
        end
      when "anatomy"
        yield "give at least two parts, each with a caption" if rows.size < 2
      end
      prefix + table.to_html
    end

    # Spreadsheets write 1,200 for 1200. A comma in any other place, as in 1,5, stays and is refused.
    def self.ungroup(text) = text.match?(/\A-?[1-9]\d{0,2}(?:,\d{3})+(?:\.\d+)?\z/) ? text.delete(",") : text

    # Japanese input methods write full-width digits and signs.
    def self.halfwidth(text) = text.tr("０-９．，－−＋", "0-9.,\\-\\-+").delete_prefix("+")

    # Returns the numbers without the unit that they share, and the unit, as in ¥1,200, 30% or 120円.
    def self.split_unit(shown)
      texts = shown.map { |text| halfwidth(text) }
      units = texts.map { |text| [text[/\A-?([¥￥$€£])/, 1].to_s, text[UNIT].to_s] }
      other = units.index { |unit| unit != units.first }
      yield "give all numbers the same unit, unlike '#{shown.first.to_s[0, 30]}' and '#{shown.fetch(other)[0, 30]}'" if other
      before, after = units.fetch(0) #: [String, String]
      [texts.map { |text| text.sub(before, "").delete_suffix(after) }, before, after]
    end

    def self.decimal(text, shown)
      text = ungroup(text)
      yield "use nonnegative decimal values, such as 12, 1,200, 4.5 or 30%, instead of '#{shown[0, 30]}'" unless /\A\d+(?:\.\d+)?\z/.match?(text) && text.to_f.finite?
      text.to_f
    end

    def self.waterfall(rows)
      shown = rows.flat_map { |row| row.css("td").drop(1).map { |cell| cell.text.strip } }
      texts, = split_unit(shown) { |message| yield message }
      help = "give a nonnegative start and positive duration with a finite end time"
      # @type var timings: Array[[Float, Float]]
      timings = rows.each_index.map do |index|
        start, duration = [0, 1].map { |offset| decimal(texts.fetch((index * 2) + offset), shown.fetch((index * 2) + offset)) { |message| yield message } } #: [Float, Float]
        yield help unless duration.positive? && (start + duration).finite?
        [start, duration]
      end
      finish = timings.map { |start, duration| start + duration }.max || raise
      rows.each_with_index do |row, i|
        start, duration = timings.fetch(i)
        row["style"] = "--suada-start: #{(start / finish * 100).round(4)}%; --suada-width: #{(duration / finish * 100).round(4)}%"
      end
    end

    def self.mark_replies(table, rows)
      rows.each do |row|
        cell = row.at_css("td:last-child") || raise
        kind = cell.text.strip
        yield "write reply in the fourth column for a dashed arrow, or leave it empty" unless kind.empty? || kind.casecmp?("reply")
        row["data-reply"] = "" unless kind.empty?
        cell.remove
      end
      table.at_css("thead th:last-child")&.remove
    end

    def self.sequence(table, rows)
      # @type var actors: Hash[String, Integer]
      actors = {}
      ends = rows.map { |row| row.css("td").take(2).map { |cell| actors[cell.text.strip] ||= actors.size + 1 } }
      yield if actors.size < 2
      rows.zip(ends) do |row, positions|
        from, to = positions.to_a.fetch(0), positions.to_a.fetch(1)
        # A message to its own sender stands next to the line of the sender, on the side of a neighbor.
        row["data-self"], to = "", from < actors.size ? from + 1 : from - 1 if from == to
        row["data-direction"] = from < to ? "right" : "left"
        row["style"] = "--suada-start: #{[from, to].min}; --suada-span: #{(from - to).abs + 1}"
      end
      size = sequence_size(rows, actors)
      limit = "font-size: min(1em, #{size}px)" if size
      table["style"] = ["--suada-actors: #{actors.size}", limit].compact.join("; ")
      labels = actors.keys.map { |name| "<span>#{CGI.escapeHTML(name)}</span>" }
      %(<div class="suada-actors" aria-hidden="true"#{%( style="#{limit}") if limit}>#{labels.join}</div>)
    end

    # The largest text in pixels at which a long sequence fits below a heading, or nil if it fits at any size of the themes.
    def self.sequence_size(rows, actors)
      sizes = [44, 40, 36, 32, 28, 26, 24, 22, 20]
      size = sizes.find do |pixels|
        column = 1184.0 / pixels / actors.size
        lines = ->(text, room) { (LineChart.width(text.strip) * 0.85 / room).ceil } #: ^(String, Float) -> Integer
        messages = rows.sum(0.0) do |row|
          from, to, message = row.css("td").map(&:text)
          span = (actors.fetch(from.to_s.strip) - actors.fetch(to.to_s.strip)).abs
          (lines.call(message.to_s, span.zero? ? [column - 2.3, 0.5].max.to_f : column * span) * 1.4) + 0.92
        end
        (messages + (actors.keys.map { |name| lines.call(name, column) }.max.to_i * 1.4)) * pixels <= 480
      end
      size == sizes.first ? nil : size || sizes.last
    end
    private_class_method :sequence_size

    def self.current_line(table, chart, active)
      heads = table.css("thead th").drop(1)
      yield "select a line from 1 through #{heads.size}" unless /\A[1-9]\d*\z/.match?(active) && active.to_i <= heads.size
      index = active.to_i - 1
      root = Nokogiri::HTML5.fragment(chart)
      # The names are either above the chart or at the ends of the lines.
      [root.css("g").to_a, root.css(".suada-line-names > span, .suada-end").to_a, heads].each { |items| items.fetch(index)["aria-current"] = "step" }
      root.to_html
    end

    def self.current_item(list, active)
      items = list.xpath("./*/li").to_a
      if /\A\d+\z/.match?(active)
        position = active.to_i
        return position.between?(1, items.size) ? items[position - 1] : nil
      end
      matches = items.select do |item|
        item.text.strip.casecmp?(active) || item.css("[data-k]").any? { |node| node["data-k"] == active }
      end
      matches.first if matches.one?
    end
    private_class_method :row_widths, :date_width, :metric_size, :metrics, :value_size, :common_size, :render_table, :decimal, :waterfall, :mark_replies, :sequence, :current_line, :current_item
  end
end
