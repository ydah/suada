# frozen_string_literal: true

require_relative "checker"

module Suada
  module Mapper
    Frame = Data.define(:source, :step, :layout, :assigned, :unassigned)
    module_function

    def assign(source, step, layout, path, previous)
      assigned = layout.slots.transform_values { nil }
      fragments = step.fragments
      inherited = {}
      if step.attrs[:carry] && previous
        # Only the preceding assignment knows the name of an implicitly mapped image slot.
        inherited = previous.assigned
        fragments = fragments.drop(step.carried.size)
      end
      unassigned = []
      slide = Frame.new(source:, step:, layout:, assigned:, unassigned:)
      title = Fragment.title(fragments)
      fragments.each do |part|
        if part.kind == :slot_group
          unless assigned.key?(part.slot)
            Checker.fail_slide!(slide, path, :layout, part.line, "unknown slot '#{part.slot}' in layout '#{layout.name}'",
                                "use one of these slots: #{assigned.keys.join(', ')}")
          end
          (assigned[part.slot] ||= []).concat(part.children)
        else
          name = destination(part, title, slide, path)
          assigned.key?(name) ? (assigned[name] ||= []) << part : unassigned << [name, part]
        end
      end
      assigned.each { |name, items| assigned[name] = (items || inherited.fetch(name, [])).freeze }
      assigned.freeze
      unassigned.freeze
      slide
    end

    def destination(part, title, slide, path)
      name = Fragment.destination(part, title)
      return name unless name == :image

      names = slide.layout.slots.values.select { |slot| slot.accepts == :image }.map(&:name)
      if names.size > 1
        Checker.fail_slide!(slide, path, :layout, part.line, "multiple image slots in layout '#{slide.layout.name}'",
                            "use an explicit slot group to choose one of: #{names.join(', ')}")
      end
      names.first || :unassigned_image
    end

    def select(source, step, layouts, path, previous = nil)
      request = step.attrs[:layout] || source.settings[:layout]
      header = "slide #{source.number} ('#{source.key}'), step #{step.number}, #{File.basename(path)}:#{step.line}"
      if request || layouts.one?
        selected = request ? layouts.find { |layout| layout.name == request } : layouts.first
        unless selected
          raise BuildError.new(kind: :dispatch, file: path, line: step.line, slide_number: source.number,
                               slide_key: source.key, step_number: step.number, message: "unknown layout '#{request}'",
                               help: "choose one of: #{layouts.map(&:name).join(', ')}")
        end
        return [assign(source, step, selected, path, previous), "#{header}\n=> #{selected.name} (#{request ? 'explicit' : 'only layout'})"]
      end

      matches = []
      rows = layouts.map do |layout|
        slide = assign(source, step, layout, path, previous)
        Checker.check_slide!(slide, path)
        matches << slide
        "  #{layout.name}  matched"
      rescue BuildError => e
        "  #{layout.name}  #{e.kind}: #{e.message}"
      end
      if matches.one?
        match = matches.first
        return [match, ([header] + rows + ["=> #{match.layout.name} (type-driven dispatch)"]).join("\n")]
      end

      message = if matches.empty?
                  "no layout matches:\n#{rows.join("\n")}"
                else
                  "multiple layouts match: #{matches.map { |slide| slide.layout.name }.join(', ')}"
                end
      raise BuildError.new(kind: :dispatch, file: path, line: step.line, slide_number: source.number,
                           slide_key: source.key, step_number: step.number, message:, help: 'choose a layout with <!-- {"layout":"name"} --> or adjust the slot contracts')
    end
  end
end
