# frozen_string_literal: true

require_relative "checker"

module Suada
  module Mapper
    class Frame < Data.define(:source, :step, :layout, :assigned, :unassigned, :components)
      def component_layouts
        components.values.flat_map { |frame| [frame.layout, *frame.component_layouts] }
      end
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
      fragments.each do |part|
        if part.is_a?(Fragment::SlotGroup)
          unless layout.slots.key?(part.slot)
            Checker.fail_slide!(slide, path, :layout, part.line, "unknown slot '#{part.slot}' in layout '#{layout.name}'",
                                "use one of these slots: #{layout.slots.keys.join(', ')}")
          end
          (assigned[part.slot] ||= []).concat(part.children)
        else
          name = destination(part, title, slide, path)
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

      names = slide.layout.slots.values.select { |slot| slot.accepts_kind?(:image) }.map(&:name)
      if names.size > 1
        Checker.fail_slide!(slide, path, :layout, part.line, "multiple image slots in layout '#{slide.layout.name}'",
                            "use an explicit slot group to choose one of: #{names.join(', ')}")
      end
      names.first || :unassigned_image
    end

    def select(source, step, layouts, path, previous = nil, dispatch: "strict")
      request = step.attrs[:layout] || source.settings[:layout]
      header = "slide #{source.number} ('#{source.key}'), step #{step.number}, #{File.basename(path)}:#{step.line}"
      if request || layouts.one?
        selected = request ? layouts.find { |layout| layout.name == request } : layouts.first
        unless selected
          raise BuildError.new(kind: :dispatch, code: "SU0401", file: path, line: step.line, slide_number: source.number,
                               slide_key: source.key, step_number: step.number, message: "unknown layout '#{request}'",
                               help: "choose one of: #{layouts.map(&:name).join(', ')}")
        end
        return [assign(source, step, selected, path, previous), "#{header}\n=> #{selected.name} (#{request ? 'explicit' : 'only layout'})"]
      end

      matches = [] #: Array[Frame]
      rows = layouts.map do |layout|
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
