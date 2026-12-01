# frozen_string_literal: true

module Suada
  module Motion
    module Glyphs
      COLUMNS = /\A\d+:\d+(?:-\d+)?(?:\s+\d+:\d+(?:-\d+)?)*\z/
      module_function

      def render(code, frame, path, part)
        if part.source.size > 2000
          Checker.fail_slide!(frame, path, :motion, part.line, "code block exceeds 2000 characters", "split the code into smaller blocks")
        end
        # @type var marks: Hash[Integer, String]
        marks = {}
        part.attrs.each do |name, value|
          next unless name.to_s.start_with?("mark-")

          tone = name.to_s.delete_prefix("mark-")
          positions(part.source, value).each do |index|
            raise ArgumentError, "overlapping markers at character #{index + 1}" if marks[index] && marks[index] != tone
            marks[index] = tone
          end
        rescue ArgumentError => e
          Checker.fail_slide!(frame, path, :motion, part.line, "#{name} #{e.message}", "specify a unique substring or a line:column range")
        end
        wipe = part.attrs.fetch(:wipe, "").split
        index = 0
        code.xpath(".//text()").each do |node|
          html = node.text.each_char.map do |char|
            i = index
            index += 1
            next "\n" if char == "\n"

            tone = marks[i]
            mark = tone ? %( data-mark="#{tone}") : ""
            mark += ' data-mark-in="wipe"' if wipe.include?(tone)
            %(<span class="suada-g" data-i="#{i}"#{mark}>#{CGI.escapeHTML(char)}</span>)
          end.join
          node.replace(html)
        end
      end

      def positions(text, spec)
        lines = text.split("\n", -1)
        offsets = [0]
        lines.each { |line| offsets << (offsets.last + line.size + 1) }
        if COLUMNS.match?(spec)
          return spec.split.flat_map do |range|
            coordinates = range.split(/[:-]/).map(&:to_i)
            row = coordinates.fetch(0)
            first = coordinates.fetch(1)
            last = coordinates.fetch(2, first)
            unless row.between?(1, lines.size) && first.between?(1, last) && last <= lines[row - 1].size
              raise ArgumentError, "'#{range}' is out of range"
            end
            (first..last).map { |col| offsets[row - 1] + col - 1 }
          end
        end

        # @type var hits: Array[Integer]
        hits = []
        start = 0
        while (i = text.index(spec, start))
          hits << i
          start = i + 1
        end
        raise ArgumentError, "'#{spec}' does not occur" if hits.empty?
        if hits.size > 1
          locations = hits.map do |i|
            row = offsets.bsearch_index { |offset| offset > i } || lines.size
            "#{row}:#{i - offsets[row - 1] + 1}"
          end
          raise ArgumentError, "'#{spec}' occurs #{hits.size} times (at #{locations.join(', ')})"
        end
        hits.first...(hits.first + spec.size)
      end

      def assign(blocks, previous, origins, frame, path)
        # Each old block can supply continuity once. Named, identical, then same-slot matches take priority.
        available = previous.dup
        # @type var matched: Hash[_Node, _Node]
        matched = {}
        [:key, :text, :slot].each do |group|
          blocks.each do |block|
            next if matched.key?(block)
            next if group != :key && origins.key?(block)
            signature = block_group(block, group)
            next unless signature
            i = available.index { |old| block_group(old, group) == signature }
            matched[block] = available.delete_at(i) if i
          end
        end

        blocks.each_with_index do |block, index|
          previous_block = matched[block]
          # @type var inherited: indices
          inherited = previous_block ? align(previous_block, block) : {}
          from = origins[block]
          if from && !from.key?("data-suada-glyphs")
            Checker.fail_slide!(frame, path, :motion, block["data-suada-line"].to_i,
                                "from='#{block["data-from"]}' does not name a glyph block", "choose a code block with the glyphs attribute")
          end
          derived = from ? align(from, block) : nil
          flow = block.key?("data-suada-flow")
          basis = from || previous_block
          # @type var between: indices
          between = flow && basis ? replacements(derived || inherited, basis.text.size, block.text.size) : {}
          old_keys = glyph_keys(previous_block)
          source_keys = from ? glyph_keys(from) : old_keys
          prefix = "#{frame.source.number}.#{frame.step.number}.#{index + 1}"
          block["data-plate-key"] = previous_block&.[]("data-plate-key") || "~p#{prefix}" unless block["data-k"]
          block.css(".suada-g").each do |node|
            i = node["data-i"].to_i
            keep = old_keys[inherited[i]]
            node["data-k"] = keep || "~g#{prefix}.#{i}"
            next if keep
            origin_key = source_keys[derived&.[](i) || between[i]]
            next unless origin_key
            node["data-from"] = origin_key
            source_step = block["data-from-step"]
            node["data-from-step"] = source_step if source_step
          end
          block.remove_attribute("data-suada-flow")
        end
      end

      def replacements(alignment, source_length, target_length)
        # @type var origins: indices
        origins = {}
        old_start = new_start = 0
        alignment.merge(target_length => source_length).each do |new_end, old_end|
          count = [old_end - old_start, new_end - new_start].min
          count.times { |i| origins[new_start + i] = old_start + i }
          old_start = old_end + 1
          new_start = new_end + 1
        end
        origins
      end

      def align(previous, block)
        Diff.pairs(previous.text.chars, block.text.chars).to_h { |a, b| [b, a] }
      end

      def glyph_keys(block)
        return {} unless block
        block.css(".suada-g").to_h { |g| [g["data-i"].to_i, g["data-k"].to_s] }
      end

      def block_group(block, group)
        case group
        when :key then block["data-k"]
        when :text then block.text
        when :slot then block.classes.find { |name| name.start_with?("slot-") }
        end
      end
    end
  end
end
