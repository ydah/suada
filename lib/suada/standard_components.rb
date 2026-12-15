# frozen_string_literal: true

module Suada
  module StandardComponents
    NAMES = %w[compare metric timeline references hero transform pipeline steps chain exclusions code-wall
               layers checklist code-result quote].freeze

    def self.render(part, frame, path, rendered)
      invalid = lambda do |help|
        raise BuildError.for_frame(frame, path, :accepts, part.line, "invalid content for '#{part.name}'", help)
      end
      active = part.active
      if active && !%w[pipeline steps chain layers].include?(part.name)
        invalid.call("use active only on a pipeline, steps list, chain or layers")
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
    private_class_method :current_item
  end
end
