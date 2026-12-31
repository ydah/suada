# frozen_string_literal: true

require_relative "checker"

module Suada
  module Mapper
    class Frame < Data.define(:source, :step, :layout, :assigned, :unassigned, :components)
      def component_layouts
        components.values.flat_map { |frame| [frame.layout, *frame.component_layouts] }
      end

      # Every step gets three columns, so that the text does not move when the middle one appears.
      def columns
        return [] unless layout.file == AssetResolver::NAMED["columns"]

        thirds = source.steps.any? { |step| step.fragments.any? { |part| part.is_a?(Fragment::SlotGroup) && part.slot == "middle" } }
        thirds ? %w[left middle right] : %w[left right]
      end

      # The part of the width of the slide that a component has, with an allowance for the gaps between columns.
      def share(part)
        name = columns.find { |column| assigned.fetch(column).any? { |item| item.equal?(part) } }
        name ? shares.fetch(name) : 1.0
      end

      def shares
        widths = source.settings[:widths].to_s.split(":").map(&:to_i)
        widths = columns.map { 1 } if widths.size != columns.size
        columns.zip(widths).to_h { |name, width| [name, width.to_i * (1 - (0.04 * (columns.size - 1))) / widths.sum] }
      end

      # Whether the slide shows a value from elsewhere in the deck, such as the number of slides or the sections.
      def binds_values? = layout.binds_values? || assigned.any? { |_, items| agenda?(items) }

      private

      def agenda?(parts) = parts.any? { |part| part.is_a?(Fragment::Component) && (part.name == "agenda" || agenda?(part.children)) }
    end
    module_function

    def assign(source, step, layout, path, previous)
      assigned = {} #: assignments
      fragments = step.fragments
      inherited = {} #: assignments
      if step.attrs[:carry] && previous
        # Only the preceding assignment knows the name of an implicitly mapped image slot.
        inherited = previous.assigned
        fragments = fragments.drop(step.carried.size)
      end
      unassigned = [] #: unassigned
      slide = Frame.new(source:, step:, layout:, assigned:, unassigned:, components: {})
      title = Fragment.title(fragments)
      # This slot keeps the order of the Markdown. Without a request, it could make a second layout match the slide.
      ordered = layout.slots.key?("content") && (step.attrs[:layout] || source.settings[:layout]) == layout.name
      fragments.each do |part|
        if part.is_a?(Fragment::SlotGroup)
          unless layout.slots.key?(part.slot)
            help = Hint.near(part.slot, layout.slots.keys, "use one of these slots: #{layout.slots.keys.join(', ')}")
            help = 'add <!-- {"layout":"columns"} --> to the slide' if %w[left middle right].include?(part.slot) && layout.slots.keys.none?(/left|right/)
            raise BuildError.for_frame(slide, path, :layout, part.line, "unknown slot '#{part.slot}' in layout '#{layout.name}'", help)
          end
          (assigned[part.slot] ||= []).concat(part.children)
        else
          name = destination(part, title, slide, path)
          name = "content" if ordered && name != "title" && !(name.is_a?(String) && layout.slots.key?(name))
          name.is_a?(String) && layout.slots.key?(name) ? (assigned[name] ||= []) << part : unassigned << [name, part]
        end
      end
      layout.slots.each_key { |name| assigned[name] ||= inherited.fetch(name, []) }
      unless source.footnotes.empty?
        name = "footnotes"
        assigned[name] = assigned[name].reject { |part| part.is_a?(Parser::Footnotes::List) } if assigned.key?(name)
        if (list = Parser::Footnotes.list(source.footnotes, assigned.values.flatten, step.callouts))
          if layout.slots.key?(name)
            assigned[name] = assigned.fetch(name) + [list]
          else
            unassigned << [name, list]
          end
        end
      end
      assigned.each_value(&:freeze)
      assigned.freeze
      unassigned.freeze
      slide
    end

    def destination(part, title, slide, path)
      name = Fragment.destination(part, title)
      return name unless name == :image

      names = slide.layout.slots.values.select { |slot| part.is_a?(Fragment::Image) && slot.accepts_part?(part, path) }.map(&:name)
      if names.size > 1
        raise BuildError.for_frame(slide, path, :layout, part.line, "multiple image slots in layout '#{slide.layout.name}'",
                                   "use an explicit slot group to choose one of: #{names.join(', ')}")
      end
      names.first || :unassigned_image
    end

    def select(source, step, layouts, path, previous = nil, dispatch: "strict")
      request = step.attrs[:layout] || source.settings[:layout]
      header = "slide #{source.number} ('#{source.key}'), step #{step.number}, #{File.basename(path)}:#{step.line}"
      candidates = layouts.reject { |layout| AssetResolver::NAMED.value?(layout.file) }
      if request || candidates.one?
        selected = request ? layouts.find { |layout| layout.name == request } : candidates.first
        unless selected
          raise UnknownLayout.new(request, layouts.map(&:name) | AssetResolver::NAMED.keys, path, source, step)
        end
        return [assign(source, step, selected, path, previous), "#{header}\n=> #{selected.name} (#{request ? 'explicit' : 'only layout'})"]
      end

      matches = [] #: Array[Frame]
      rows = candidates.map do |layout|
        slide = assign(source, step, layout, path, previous)
        Checker.check_slide!(slide, path)
        matches << slide
        "  #{layout.name}  matched"
      rescue BuildError => e
        "  #{layout.name}  #{e.kind}: #{e.message}"
      end
      label = "type-driven dispatch"
      if dispatch == "ranked" && matches.size > 1
        groups = matches.group_by do |frame|
          [-frame.layout.priority, frame.assigned.count { |_name, parts| parts.empty? }, frame.layout.slots.size]
        end
        matches = groups.fetch(groups.keys.min || raise)
        label = "ranked dispatch"
      end
      if matches.one?
        match = matches.fetch(0)
        return [match, ([header] + rows + ["=> #{match.layout.name} (#{label})"]).join("\n")]
      end

      message = if matches.empty?
                  "no layout matches:\n#{rows.join("\n")}"
                else
                  "multiple layouts match: #{matches.map { |slide| slide.layout.name }.join(', ')}"
                end
      code = matches.empty? ? "SU0403" : "SU0402"
      help = 'choose a layout with <!-- {"layout":"name"} --> or adjust the slot contracts'
      help = "give one matching layout a higher data-priority or #{help}" if dispatch == "ranked" && !matches.empty?
      raise BuildError.new(kind: :dispatch, code:, file: path, line: step.line, slide_number: source.number,
                           slide_key: source.key, step_number: step.number, message:, help:)
    end
  end
end
