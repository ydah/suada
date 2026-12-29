# frozen_string_literal: true

module Suada
  module Checker
    module_function

    def check_slide!(slide, path)
      slide.layout.slots.each_value do |slot|
        wrong = slide.assigned.fetch(slot.name).find { |part| !slot.accepts_part?(part, path) }
        next unless wrong

        target = ACCEPTS.find { |_name, kinds| kinds.include?(wrong.kind) }&.first
        raise BuildError.for_frame(slide, path, :accepts, wrong.line,
                                   "slot '#{slot.name}' accepts #{slot.accepts_label}, but got #{wrong.kind}",
                                   "change the layout accepts to '#{target}' or move this content to a #{target} slot")
      end
      slide.layout.slots.each_value do |slot|
        items = slide.assigned.fetch(slot.name)
        next if slot.arity.allows?(items.size)

        excess = slot.arity.max && items[slot.arity.max]
        slip = slot.name == "title" && slide.assigned.values.flatten.any? { |part| part.is_a?(Fragment::Paragraph) && part.html.match?(/\A(?:<p>)?#/) }
        help = if items.empty? && slip
                 "put a normal space after the # of the heading"
               elsif items.empty?
                 slot.name == "title" ? 'add a heading for the title slot or hide the title with <!-- {"layout":"untitled"} -->' : "add content for the #{slot.name} slot"
               elsif slot.accepts == :code
                 "use a layout with more code capacity or remove one code block"
               else
                 "adjust the #{slot.name} slot arity or move excess content to another slot"
               end
        raise BuildError.for_frame(slide, path, :arity, excess ? excess.line : slide.step.line,
                                   "slot '#{slot.name}' got #{items.size} item(s), but layout '#{slide.layout.name}' allows #{slot.arity}", help)
      end
      leftover = slide.unassigned.first
      if leftover
        name, part = leftover
        choices = slide.layout.slots.values.select { |slot| slot.accepts_part?(part, path) }.map(&:name)
        if choices.size > 1
          raise BuildError.for_frame(slide, path, :residual, part.line, "layout '#{slide.layout.name}' needs a slot for this #{part.kind}",
                                     "put it between ::: {slot=#{choices.first}} and ::: or choose one of: #{choices.join(', ')}")
        end
        help = if part.kind == :image
                 "add an image slot to the layout or remove the image"
               else
                 "add a '#{name}' slot to the layout or remove the #{part.kind}"
               end
        raise BuildError.for_frame(slide, path, :residual, part.line, "no slot in layout '#{slide.layout.name}' accepts this #{part.kind}",
                                   help)
      end
      slide
    end
  end
end
