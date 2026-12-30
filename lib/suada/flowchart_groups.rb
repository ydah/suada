# frozen_string_literal: true

module Suada
  module Flowchart
    # Keeps the boxes of a group together, so that its frame contains no other box.
    module Groups
      # The space between a frame and its boxes, in em.
      PAD = 0.5
      # The items stand in this order from top to bottom, or from left to right. A block without a title is a single box or lane.
      Block = Data.define(:title, :items)

      module_function

      # The height of the titles, which all have the room of the longest one.
      def title(size, lines = 1) = (Flowchart.small(size) * ((lines * 1.2) + 0.3)) + 0.1

      # The most lines that a title needs in its frame.
      def lines(ranks, blocks, down, size, box, space, gaps)
        blocks.filter_map do |block|
          next unless block.title

          counts, spots = spread(ranks, block)
          frame = (2 * PAD) + (down ? (counts.max.to_i * (box + space)) - space : (spots.count * box) + gaps[spots.min.to_i...spots.max.to_i].to_a.sum(0.0))
          wrap(text(block), (frame / Flowchart.small(size)) - 1.2)
        end.max.to_i
      end

      # A title that fits only by a small margin can break sooner in the font of a theme.
      def wrap(text, room)
        return 1 if LineChart.width(text) <= room

        lines, used = 1, 0.0
        text.scan(/[[:ascii:]&&[^ ]]+ *|[^[:ascii:]]| +/).each do |part|
          width = LineChart.width(part.to_s.rstrip) * 1.1
          lines, used = lines + 1, 0.0 if used.positive? && used + width > room
          lines += (width / room).ceil - 1 if width > room
          used += LineChart.width(part.to_s) * 1.1
        end
        lines
      end

      def text(block) = Nokogiri::HTML5.fragment(block.title.to_s).text

      # The number of boxes of a block in each rank, and the ranks from its first to its last box.
      def spread(ranks, block)
        counts = ranks.map { |rank| (rank & block.items).size }
        [counts, (counts.index(&:positive?).to_i..counts.rindex(&:positive?).to_i)]
      end

      # The narrowest box with which each title fits above the boxes of its frame.
      def least(ranks, blocks, down)
        blocks.filter_map do |block|
          next unless block.title

          counts, spots = spread(ranks, block)
          across = down ? counts.max.to_i : spots.count
          # The smallest gaps between the boxes also hold a part of the title.
          gaps = (across - 1) * (down ? SPACE : 2.2)
          ((LineChart.width(text(block)) + 0.2 - gaps) / across).clamp(0.0, LONGEST)
        end.max.to_f
      end

      # Sorts the blocks by the places of their neighbors, and keeps the order with the fewest crossings.
      def arrange(ranks, chains, groups)
        grouped = groups.flat_map(&:items)
        blocks = groups + (ranks.flatten - grouped).map { |item| Block.new(nil, [item]) }
        pairs = Flowchart.links(chains)
        blocks = blocks.sort_by.with_index { |block, index| [block.items.sum { |item| share(ranks, item) } / block.items.size, index] }
        orders = [apply(ranks, blocks)]
        8.times do
          current = orders.fetch(-1)
          blocks = blocks.sort_by.with_index do |block, index|
            near = block.items.flat_map { |item| Flowchart.neighbors(pairs, item) } - block.items
            near = block.items if near.empty?
            [near.sum { |item| share(current, item) } / near.size, index]
          end
          orders << apply(ranks, blocks)
        end
        best = orders.min_by.with_index { |order, index| [Flowchart.crossings(order, pairs), index] } || ranks
        [best, sorted(best, blocks)]
      end

      def share(ranks, item)
        rank = ranks.find { |items| items.include?(item) } || raise
        (rank.index(item).to_i + 0.5) / rank.size
      end

      def apply(ranks, blocks)
        places = blocks.each_with_index.flat_map { |block, index| block.items.map { |item| [item, index] } }.to_h
        ranks.map { |rank| rank.sort_by.with_index { |item, index| [places.fetch(item), index] } }
      end

      # The order of the blocks that a chosen order of the ranks came from.
      def sorted(ranks, blocks)
        left = blocks
        found = [] #: Array[Block]
        until left.empty?
          heads = ranks.map { |rank| (rank - found.flat_map(&:items)).first }
          block = left.find { |item| ranks.each_with_index.all? { |rank, index| (rank & item.items).empty? || item.items.include?(heads.fetch(index)) } } || raise
          found << block
          left -= [block]
        end
        found
      end

      # Moves each item to its wish or past the items before it. Returns the centers and the end of the last block.
      def sweep(ranks, blocks, size, space, before, after, wishes)
        edges = Array.new(ranks.size, 0.0)
        centers = {} #: Hash[Integer, Float]
        blocks.each do |block|
          spots = ranks.each_index.select { |index| ranks.fetch(index).intersect?(block.items) }
          span = spots.min.to_i..spots.max.to_i
          start = edges[span].to_a.max.to_f + (block.title ? before : 0)
          stop = start
          spots.each do |index|
            edge = start
            (ranks.fetch(index) & block.items).each do |item|
              half = size.call(item) / 2
              centers[item] = [wishes.fetch(item, 0.0), edge + half].max.to_f
              edge = centers.fetch(item) + half
              stop = [stop, edge].max.to_f
              edge += space
            end
          end
          span.each { |index| edges[index] = stop + (block.title ? after : 0) + space }
        end
        [centers, edges.max.to_f - space]
      end

      def extent(ranks, blocks, size, space, before)
        sweep(ranks, blocks, size, space, before, PAD, {}).last
      end

      # Like Flowchart.place. The mean of the first and the last place for a wish keeps all distances.
      def place(ranks, blocks, chains, size, space, all, before)
        pairs = Flowchart.links(chains)
        first = ->(wishes) { sweep(ranks, blocks, size, space, before, PAD, wishes).first } #: ^(Hash[Integer, Float]) -> Hash[Integer, Float]
        last = lambda do |wishes|
          sweep(ranks.map(&:reverse), blocks.reverse, size, space, PAD, before, wishes.transform_values { |wish| all - wish }).first.transform_values { |center| all - center }
        end #: ^(Hash[Integer, Float]) -> Hash[Integer, Float]
        low, high = first.call({}), last.call({})
        centers = low.to_h { |item, center| [item, (center + high.fetch(item)) / 2] }
        bend = ->(spots) { pairs.sum { |from, to| (spots.fetch(from) - spots.fetch(to))**2 }.round(6) } #: ^(Hash[Integer, Float]) -> Float
        near = low.keys.to_h { |item| [item, Flowchart.neighbors(pairs, item)] }
        best = centers
        12.times do
          wishes = centers.to_h { |item, center| [item, near.fetch(item).sum(center) { |other| centers.fetch(other) }.fdiv(near.fetch(item).size + 1)] }
          up, down = first.call(wishes), last.call(wishes)
          centers = wishes.to_h { |item, _| [item, ([up.fetch(item), high.fetch(item)].min.to_f + [down.fetch(item), low.fetch(item)].max.to_f) / 2] }
          best = centers if bend.call(centers) < bend.call(best)
        end
        best
      end
    end
  end
end
