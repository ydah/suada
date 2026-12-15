# frozen_string_literal: true

module Suada
  module StandardComponents
    NAMES = %w[compare metric timeline references hero transform pipeline steps chain exclusions code-wall].freeze

    def self.render(part, frame, path, rendered)
      invalid = lambda do |help|
        raise BuildError.for_frame(frame, path, :accepts, part.line, "invalid content for '#{part.name}'", help)
      end
      active = part.active
      if active && !%w[pipeline steps chain].include?(part.name)
        invalid.call("use active only on a pipeline, steps list or chain")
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
      when "timeline", "pipeline", "steps", "chain"
        invalid.call("write one Markdown list") unless kinds == [:list]
        if active
          list = Nokogiri::HTML5.fragment(body)
          current = current_item(list, active)
          invalid.call("set active to a unique label, motion key or item number starting at 1") unless current
          current["aria-current"] = "step"
          body = list.to_html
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
