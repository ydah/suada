# frozen_string_literal: true

module Suada
  module Structures
    NAMES = %w[tree traversal stack].freeze
    module_function

    def expand(slide, path)
      steps = slide.steps
      steps.each do |step|
        candidates = step.fragments.select do |part|
          part.is_a?(Fragment::Component) && %w[traversal stack].include?(part.name) && !part.active && yield(part)
        end
        part = candidates.first
        next unless part.is_a?(Fragment::Component)
        unless steps.one? && candidates.one?
          invalid(path, part.line, "ambiguous automatic steps", "set active on each structure or use one per slide without +++")
        end

        count = part.name == "stack" ? operations(part, path).size : tree(part, path).css("li").count * 2
        invalid(path, part.line, "slide exceeds 200 steps", "split the structure across slides") if count > 200
        return (1..count).map do |number|
          fragments = step.fragments.map { |fragment| fragment.equal?(part) ? part.with(active: number.to_s) : fragment }
          line = part.name == "stack" ? part.children.fetch(0).line + number : step.line
          prefix = slide.settings[:first_step]
          attrs = prefix && number > 1 ? step.attrs.merge(name: "#{prefix}-#{number}") : step.attrs
          step.with(number:, fragments:, line:, attrs:)
        end
      end
      steps
    end

    def render(part, frame, path)
      if part.name != "tree" && !part.active
        invalid(path, part.line, "automatic steps require a top-level component", "set active on nested structures")
      end
      body = part.name == "stack" ? render_stack(part, frame, path) : render_tree(part, path)
      %(<div class="suada-#{part.name}">#{body}</div>)
    rescue BuildError => e
      raise e.with_slide(frame.source.number, frame.source.key, frame.step.number)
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
      invalid(path, part.line, "expected a tree with one root", "write one nested Markdown list")
    end

    def render_tree(part, path)
      doc = tree(part, path)
      events = [] #: Array[event]
      visit(doc.at_css("li") || raise, events, part, path)
      return doc.to_html unless part.active

      action, node = events.fetch(selected(part, path, events.size))
      node["aria-current"] = "step"
      caption = %(<div class="suada-action">#{action}</div>) if part.name == "traversal"
      "#{doc.to_html}#{caption}"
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
        invalid(path, part.line, "expected stack operations", "write one nonempty code block with one operation per line")
      end
      depth = 0
      code.source.lines.map.with_index(1) do |line, index|
        action = line.strip
        count = 0
        value = nil
        case action
        when /\Apush\s+(.+)\z/ then value = $1
        when "pop" then count = 1
        when /\Areduce\s+([1-9]\d*)\s+(.+)\z/
          count = $1.to_i
          value = $2
        else
          invalid(path, code.line + index, "unknown stack operation", "write push VALUE, pop or reduce COUNT VALUE")
        end
        invalid(path, code.line + index, "stack underflow", "push more values before #{action}") if count > depth
        depth += (value ? 1 : 0) - count
        [action, count, value]
      end
    end

    def render_stack(part, frame, path)
      ops = operations(part, path)
      current = selected(part, path, ops.size)
      values = [] #: Array[String]
      input = [] #: Array[String]
      prefix = "~stack.#{frame.source.number}.#{part.line - frame.source.line}"
      ops.each_with_index do |(_action, count, value), index|
        token = %(<li data-k="#{prefix}.#{index}">#{CGI.escapeHTML(value)}</li>) if value
        if index <= current
          values.pop(count)
          values << token if token
        elsif count.zero? && token
          input << token
        end
      end
      action = CGI.escapeHTML(ops.fetch(current).first)
      %(#{row("Input", input)}<div class="suada-action">#{action}</div>#{row("Values", values)})
    end

    def row(name, values)
      %(<div class="suada-stack-#{name.downcase}"><strong>#{name}</strong><ol>#{values.join}</ol></div>)
    end

    def invalid(path, line, message, help)
      raise BuildError.new(kind: :parse, file: path, line:, message:, help:)
    end
  end
end
