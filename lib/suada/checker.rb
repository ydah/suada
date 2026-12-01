# frozen_string_literal: true

module Suada
  module Checker
    module_function

    def check_slide!(slide, path)
      slide.layout.slots.each_value do |slot|
        wrong = slide.assigned.fetch(slot.name).find { |part| !ACCEPTS.fetch(slot.accepts).include?(part.kind) }
        next unless wrong

        target = ACCEPTS.find { |_name, kinds| kinds.include?(wrong.kind) }&.first
        fail_slide!(slide, path, :accepts, wrong.line,
                    "slot '#{slot.name}' accepts #{slot.accepts}, but got #{wrong.kind}",
                    "change the layout accepts to '#{target}' or move this content to a #{target} slot")
      end
      slide.layout.slots.each_value do |slot|
        items = slide.assigned.fetch(slot.name)
        next if slot.arity.allows?(items.size)

        excess = slot.arity.max && items[slot.arity.max]
        help = if items.empty?
                 slot.name == "title" ? "add a heading for the title slot" : "add content for the #{slot.name} slot"
               elsif slot.accepts == :code
                 "use a layout with more code capacity or remove one code block"
               else
                 "adjust the #{slot.name} slot arity or move excess content to another slot"
               end
        fail_slide!(slide, path, :arity, excess ? excess.line : slide.step.line,
                    "slot '#{slot.name}' got #{items.size} item(s), but layout '#{slide.layout.name}' allows #{slot.arity}", help)
      end
      leftover = slide.unassigned.first
      if leftover
        name, part = leftover
        help = if part.kind == :image
                 "add an image slot to the layout or remove the image"
               else
                 "add a '#{name}' slot to the layout or remove the #{part.kind}"
               end
        fail_slide!(slide, path, :residual, part.line, "no slot in layout '#{slide.layout.name}' accepts this #{part.kind}",
                    help)
      end
      slide
    end

    def fail_slide!(slide, path, kind, line, message, help)
      raise BuildError.new(kind:, file: path, line:, message:, help:, slide_key: slide.source.key,
                           slide_number: slide.source.number, step_number: slide.step.number)
    end
  end
end
