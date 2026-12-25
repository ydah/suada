# frozen_string_literal: true

module Suada
  class Parser
    # Turns a slide with the reveal setting into the steps an author would otherwise write by hand.
    module Reveal
      module_function

      def expand(slide, path)
        return slide unless slide.settings[:reveal]

        groups = slide.steps.map { |step| steps(step, slide.settings[:first_step]) }
        if groups.sum(&:size) > 200
          raise BuildError.new(kind: :parse, file: path, line: slide.line, message: "slide exceeds 200 steps", help: "split the lists across slides")
        end
        starts = groups.map(&:size).inject([1]) { |sums, size| sums + [sums.fetch(-1) + size] }
        slide.with(steps: groups.flatten.map.with_index(1) { |step, number| step.with(number:) },
                   speaker_notes: slide.speaker_notes.map { |note| note.with(step: starts.fetch(note.step - 1)) }.freeze)
      end

      def steps(step, first_name)
        carried = step.carried
        fresh = step.fragments.drop(carried.size)
        count = fresh.flat_map { |part| part.is_a?(Fragment::SlotGroup) ? part.children : [part] }
                     .sum { |part| part.is_a?(Fragment::List) || part.is_a?(Fragment::Definitions) ? items(part).size : 0 }
        return [step] if count < 2

        name = step.attrs[:name] || (first_name if step.number == 1)
        (1..count).map do |shown|
          attrs = step.attrs
          attrs = { **attrs.slice(:carry, :layout), name: ("#{name}-#{shown}" if name) }.compact if shown > 1
          # A callout may point at an item that is not there yet.
          callouts = step.callouts.select { shown == count }
          step.with(fragments: carried + show(fresh, Fragment.title(fresh), [shown]), callouts:, attrs:)
        end
      end

      # Content after an unfinished list in the same slot waits, because it would move down with every item.
      def show(parts, title, left, grouped: false)
        waiting = false
        parts.filter_map do |part|
          next part.with(children: show(part.children, nil, left, grouped: true)) if part.is_a?(Fragment::SlotGroup)
          next part unless grouped || Fragment.destination(part, title) == "body"
          next if waiting
          next part unless part.is_a?(Fragment::List) || part.is_a?(Fragment::Definitions)

          size = items(part).size
          visible = [left.fetch(0), size].min
          left[0] -= visible
          waiting = visible < size
          first(part, visible) if visible.positive?
        end
      end

      def items(list, root = Nokogiri::HTML5.fragment(list.html)) = root.xpath("./*/li | ./dl/dt").to_a

      def first(list, count)
        root = Nokogiri::HTML5.fragment(list.html)
        rest = items(list, root)[count]
        rest.xpath("self::* | following-sibling::node()").each(&:remove) if rest
        list.with(html: root.to_html)
      end
    end
  end
end
