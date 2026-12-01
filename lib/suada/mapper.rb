# frozen_string_literal: true

require_relative "checker"

module Suada
  module Mapper
    Slide = Data.define(:source, :layout, :assigned, :unassigned)
    module_function

    def assign(source, layout, path)
      assigned = layout.slots.transform_values { [] }
      unassigned = []
      slide = Slide.new(source:, layout:, assigned:, unassigned:)
      title = source.fragments.select { |f| f.kind == :heading }.min_by(&:level)
      source.fragments.each do |part|
        if part.kind == :slot_group
          unless assigned.key?(part.slot)
            Checker.fail_slide!(slide, path, :layout, part.line, "unknown slot '#{part.slot}' in layout '#{layout.name}'",
                                "use one of these slots: #{assigned.keys.join(', ')}")
          end
          assigned.fetch(part.slot).concat(part.children)
        else
          name = destination(part, title, slide, path)
          assigned.key?(name) ? assigned.fetch(name) << part : unassigned << [name, part]
        end
      end
      assigned.each_value(&:freeze)
      assigned.freeze
      unassigned.freeze
      slide
    end

    def destination(part, title, slide, path)
      return "title" if part.equal?(title)

      case part.kind
      in :code then "code"
      in :heading | :paragraph | :list | :blockquote | :table then "body"
      in :image
        names = slide.layout.slots.values.select { |slot| slot.accepts == :image }.map(&:name)
        if names.size > 1
          Checker.fail_slide!(slide, path, :layout, part.line, "multiple image slots in layout '#{slide.layout.name}'",
                              "use an explicit slot group to choose one of: #{names.join(', ')}")
        end
        names.first || :unassigned_image
      end
    end

    def select(source, layouts, path)
      request = source.settings[:layout]
      header = "slide #{source.number} ('#{source.key}'), #{File.basename(path)}:#{source.line}"
      if request || layouts.one?
        selected = request ? layouts.find { |layout| layout.name == request } : layouts.first
        unless selected
          raise BuildError.new(kind: :dispatch, file: path, line: source.line, slide_number: source.number,
                               slide_key: source.key, message: "unknown layout '#{request}'",
                               help: "choose one of: #{layouts.map(&:name).join(', ')}")
        end
        return [assign(source, selected, path), "#{header}\n=> #{selected.name} (#{request ? 'explicit' : 'only layout'})"]
      end

      matches = []
      rows = layouts.map do |layout|
        slide = assign(source, layout, path)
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
      raise BuildError.new(kind: :dispatch, file: path, line: source.line, slide_number: source.number,
                           slide_key: source.key, message:, help: 'choose a layout with <!-- {"layout":"name"} --> or adjust the slot contracts')
    end
  end
end
