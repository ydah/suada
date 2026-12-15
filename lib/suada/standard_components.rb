# frozen_string_literal: true

module Suada
  module StandardComponents
    NAMES = %w[compare metric timeline references hero transform pipeline steps chain exclusions code-wall
               layers checklist code-result quote bars matrix].freeze

    def self.render(part, frame, path, rendered)
      invalid = lambda do |help|
        raise BuildError.for_frame(frame, path, :accepts, part.line, "invalid content for '#{part.name}'", help)
      end
      active = part.active
      if active && !%w[pipeline steps chain layers matrix].include?(part.name)
        invalid.call("use active only with pipeline, steps, chain, layers or matrix")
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
        unless %i[heading paragraph].include?(kinds.first) && (kinds.one? || kinds.drop(1) == [:paragraph])
          invalid.call("write one heading or paragraph followed by an optional caption paragraph")
        end
      when "references"
        invalid.call("write a list followed by an optional image") unless kinds == [:list] || kinds == %i[list image]
      when "transform"
        invalid.call("write three blocks for the input, operation and output") unless kinds.size == 3
        body = rendered.map { |html| "<div>#{html}</div>" }.join
      when "code-wall"
        invalid.call("write one code block followed by a short caption") unless kinds == %i[code paragraph]
      when "code-result"
        invalid.call("write two code blocks for the source and its output") unless kinds == %i[code code]
      when "bars", "matrix"
        invalid.call("write one Markdown table") unless kinds == [:table]
        table = Nokogiri::HTML5.fragment(body)
        rows = table.css("tbody tr").to_a
        columns = table.css("thead th").count
        if columns < 2 || rows.empty?
          invalid.call("include a header, at least two columns and at least one data row")
        end
        if part.name == "bars"
          invalid.call("use two columns for labels and values") unless columns == 2
          scale_bars(table) { invalid.call("give each bar a label and a nonnegative decimal number") }
        elsif active
          unless /\A[1-9]\d*\z/.match?(active) && active.to_i <= rows.size
            invalid.call("select a data row from 1 through #{rows.size}")
          end
          rows.fetch(active.to_i - 1)["aria-current"] = "step"
        end
        body = table.to_html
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
      when "timeline", "pipeline", "steps", "chain", "layers"
        invalid.call("write one Markdown list") unless kinds == [:list]
        if active || part.name == "layers"
          list = Nokogiri::HTML5.fragment(body)
          if part.name == "layers" && (list.at_css("li li") || list.css("li").any? { |item| item.text.strip.empty? })
            invalid.call("use a flat list with a label for each layer")
          end
          if active
            current = current_item(list, active)
            invalid.call("set active to a unique label, motion key or item number starting at 1") unless current
            current["aria-current"] = "step"
            body = list.to_html
          end
        end
      end
      %(<div class="suada-#{part.name}">#{body}</div>)
    end

    def self.scale_bars(table)
      yield if table.css("tbody td:first-child").any? { |label| label.text.strip.empty? }
      cells = table.css("tbody td:last-child").to_a
      values = cells.map do |cell|
        text = cell.text.strip
        yield unless /\A\d+(?:\.\d+)?\z/.match?(text) && text.to_f.finite?
        text.to_f
      end
      maximum = values.max || raise
      cells.each_with_index do |cell, index|
        width = maximum.zero? ? 0 : (values.fetch(index) / maximum * 100).round(4)
        cell["style"] = "--suada-bar: #{width}%"
      end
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
    private_class_method :scale_bars, :current_item
  end
end
