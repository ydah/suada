# frozen_string_literal: true

module Suada
  module Structures
    AUTOMATIC = %w[traversal stack queue].freeze
    NAMES = (%w[tree array linked-list map] + AUTOMATIC).freeze
    # The longest line of a tree that grows to the right, in its font size.
    LONGEST = 12.0
    # A tree up to this width fits in one of three columns.
    NARROW = 10.5
    module_function

    def expand(slide, path)
      steps = slide.steps
      steps.each do |step|
        candidates = step.fragments.select do |part|
          part.is_a?(Fragment::Component) && AUTOMATIC.include?(part.name) && !part.active && yield(part)
        end
        part = candidates.first
        next unless part.is_a?(Fragment::Component)
        unless steps.one? && candidates.one?
          invalid(path, part.line, "ambiguous automatic steps", "set active on each structure or use one per slide without +++")
        end

        traversal = part.name == "traversal"
        count = traversal ? tree(part, path).css("li").count * 2 : operations(part, path).size
        invalid(path, part.line, "slide exceeds 200 steps", "split the structure across slides") if count > 200
        return (1..count).map do |number|
          fragments = step.fragments.map { |fragment| fragment.equal?(part) ? part.with(active: number.to_s) : fragment }
          line = traversal ? step.line : part.children.fetch(0).line + number
          prefix = slide.settings[:first_step]
          attrs = prefix && number > 1 ? step.attrs.merge(name: "#{prefix}-#{number}") : step.attrs
          step.with(number:, fragments:, line:, attrs:)
        end
      end
      steps
    end

    def render(part, frame, path)
      if AUTOMATIC.include?(part.name) && !part.active
        invalid(path, part.line, "automatic steps require a top-level component", "set active on nested structures")
      end
      body = case part.name
             when "tree", "traversal" then render_tree(part, path)
             when "stack", "queue" then render_operations(part, frame, path)
             else render_collection(part, path)
             end
      %(<div class="suada-#{part.name}">#{body}</div>)
    rescue BuildError => e
      raise e.with_slide(frame.source.number, frame.source.key, frame.step.number)
    end

    def render_collection(part, path)
      block = part.children.first
      if part.name == "map"
        unless part.children.one? && block.is_a?(Fragment::Table)
          invalid(path, part.line, "expected a map", "write one Markdown table with key and value columns")
        end
        doc = Nokogiri::HTML5.fragment(block.html)
        items = doc.css("tbody tr").to_a
        keys = items.map { |row| (row.at_css("td") || raise).text.strip }
        if doc.css("thead th").count != 2 || keys.empty? || keys.include?("") || keys.uniq.size != keys.size
          invalid(path, part.line, "invalid map entries", "use two columns and at least one row with a unique, nonempty key")
        end
      else
        unless part.children.one? && block.is_a?(Fragment::List)
          invalid(path, part.line, "expected a list for #{part.name}", "write one flat Markdown list")
        end
        doc = Nokogiri::HTML5.fragment(block.html)
        items = doc.css("li").to_a
        if doc.at_css("li li") || items.any? { |item| item.text.strip.empty? }
          invalid(path, part.line, "invalid list for #{part.name}", "use one flat list with a label for each item")
        end
        if part.name == "array"
          items.each_with_index do |item, index|
            item.prepend_child(%(<span class="suada-index">#{index}</span>))
          end
        end
      end
      items.fetch(selected(part, path, items.size))["aria-current"] = "step" if part.active
      widen(doc, part.name)
      doc.to_html
    end

    # Gives long labels more room than the short ones that the styles are made for. All boxes keep the same width.
    def widen(doc, name)
      return unless %w[array map].include?(name)

      longest = doc.css("li, th, td").map { |cell| cell.children.reject { |node| node["class"] == "suada-index" }.sum { |node| LineChart.width(node.text.strip) } }.max.to_f
      room = name == "map" ? ((longest + 0.9) * 2) + 6 : longest + 0.6
      usual = name == "map" ? 15 : 2.6
      (doc.at_css("table, ol, ul") || raise)["style"] = "--suada-room: #{[room, usual * 2].min.round(1)}em" if room > usual
    end

    def selected(part, path, count)
      active = part.active.to_s
      unless /\A[1-9]\d*\z/.match?(active) && active.to_i <= count
        invalid(path, part.line, "invalid active step for #{part.name}", "use a number from 1 through #{count}")
      end
      active.to_i - 1
    end

    def tree(part, path)
      list = part.children.first
      if part.children.one? && list.is_a?(Fragment::List)
        doc = Nokogiri::HTML5.fragment(list.html)
        return doc if doc.xpath("./*/li").one?
      end
      invalid(path, part.line, "expected a tree with one root", "write one Markdown list with a single item at the top level and the others nested below it")
    end

    def render_tree(part, path)
      doc = tree(part, path)
      events = [] #: Array[event]
      root = doc.at_css("li") || raise
      visit(root, events, part, path)
      if part.variant
        invalid(path, part.line, "invalid variant '#{part.variant}' of #{part.name}", "use variant=right, or remove variant to grow downwards") unless part.variant == "right"
        width, height = measure(root)
        list = root.parent || raise
        list["data-grow"] = "right"
        list["style"] = "--suada-tree-width: #{width.round(1)}; --suada-tree-height: #{height.round(1)}"
      elsif (width = spread(root)) > NARROW
        list = root.parent || raise
        list["data-grow"] = "down"
        list["style"] = "--suada-tree-width: #{width.round(1)}"
      end
      return doc.to_html unless part.active

      action, node = events.fetch(selected(part, path, events.size))
      node["aria-current"] = "step"
      caption = %(<div class="suada-action">#{action}</div>) if part.name == "traversal"
      "#{doc.to_html}#{caption}"
    end

    def measure(item)
      rows = (item.at_css(".suada-node") || raise).to_html.split("<br>").map { |row| LineChart.width(Nokogiri::HTML5.fragment(row).text.strip) }
      children = item.xpath("./*/li").map { |child| measure(child) }
      width = [rows.max.to_f, LONGEST].min + 1.2
      height = (rows.sum { |row| [(row / LONGEST).ceil, 1].max } * 1.3) + 0.5
      children.empty? ? [width, height] : [width + 0.9 + children.map(&:first).max.to_f, [height, children.sum(&:last)].max]
    end

    # The width that a tree needs to grow downwards if a label can take two lines, but no word breaks.
    def spread(item)
      label = (item.at_css(".suada-node") || raise).text.strip
      whole = LineChart.width(label)
      word = label.scan(/[[:ascii:]&&[^\s-]]+/).map { |part| LineChart.width(part.to_s) }.max.to_f
      [[word, whole / 2, [whole, 4].min].max.to_f + 1.2, item.xpath("./*/li").sum(0.0) { |child| spread(child) }].max.to_f + 0.6
    end

    def visit(item, events, part, path)
      label = Nokogiri::XML::Node.new("div", item.document)
      label["class"] = "suada-node"
      branches, content = item.children.partition { |child| %w[ul ol].include?(child.name) }
      content.each { |child| label.add_child(child.remove) }
      if label.text.strip.empty? || branches.size > 1
        invalid(path, part.line, "invalid tree node", "give each item a label and at most one nested list")
      end
      item.add_child(label)
      events << ["enter", label]
      if (branch = branches.first)
        item.add_child(branch.remove)
        branch.xpath("./li").each { |child| visit(child, events, part, path) }
      end
      events << ["leave", label] if part.name == "traversal"
    end

    def operations(part, path)
      code = part.children.first
      unless part.children.one? && code.is_a?(Fragment::Code) && code.attrs.empty? && !code.source.strip.empty?
        invalid(path, part.line, "expected #{part.name} operations", "write one nonempty code block with one operation per line")
      end
      depth = 0
      code.source.lines.map.with_index(1) do |line, index|
        action = line.strip
        count = 0
        value = nil
        if part.name == "queue"
          case action
          when /\Aenqueue\s+(.+)\z/ then value = $1
          when "dequeue" then count = 1
          else
            invalid(path, code.line + index, "unknown queue operation", "write enqueue VALUE or dequeue")
          end
        else
          case action
          when /\Apush\s+(.+)\z/ then value = $1
          when "pop" then count = 1
          when /\Areduce\s+([1-9]\d*)\s+(.+)\z/
            count = $1.to_i
            value = $2
          else
            invalid(path, code.line + index, "unknown stack operation", "write push VALUE, pop or reduce COUNT VALUE")
          end
        end
        if count > depth
          invalid(path, code.line + index, "#{part.name} underflow", "#{part.name == 'queue' ? 'enqueue' : 'push'} more values before #{action}")
        end
        depth += (value ? 1 : 0) - count
        [action, count, value]
      end
    end

    def render_operations(part, frame, path)
      ops = operations(part, path)
      current = selected(part, path, ops.size)
      values = [] #: Array[Integer]
      input = [] #: Array[Integer]
      queue = part.name == "queue"
      prefix = "~#{part.name}.#{frame.source.number}.#{part.line - frame.source.line}"
      ops.each_with_index do |(_action, count, value), index|
        if index <= current
          queue ? values.shift(count) : values.pop(count)
          values << index if value
        elsif count.zero? && value
          input << index
        end
      end
      front = queue ? values.first : values.last
      row = lambda do |name, indices|
        cells = indices.map do |i|
          active = ' aria-current="step"' if i == front
          %(<li data-k="#{prefix}.#{i}"#{active}>#{CGI.escapeHTML(ops.fetch(i).last || raise)}</li>)
        end
        label = name == "input" ? "Input" : (queue ? "Queue" : "Values")
        %(<div class="suada-#{part.name}-#{name}"><strong>#{label}</strong><ol>#{cells.join}</ol></div>)
      end
      action = CGI.escapeHTML(ops.fetch(current).first)
      %(#{row.call("input", input)}<div class="suada-action">#{action}</div>#{row.call("values", values)})
    end

    def invalid(path, line, message, help)
      raise BuildError.new(kind: :parse, file: path, line:, message:, help:)
    end
  end
end
