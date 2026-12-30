# frozen_string_literal: true

module Suada
  # Draws the rows of a table as boxes with arrows between them. Lengths along the chart are percentages, so that it fits a slide or a column.
  module Flowchart
    BOXES = 30
    # The room on a slide, in em of its text.
    WIDTH = 37.0
    HEIGHT = 14.0
    SIZES = [1, 0.9, 0.8, 0.7, 0.6].freeze
    VARIANTS = %w[right down].freeze
    # The width of a box in a wide chart, the width that a long word can ask for, the space inside a box, and the space between two boxes.
    BOX = 12.0
    LONGEST = 20.0
    PADDING = 1.4
    SPACE = 0.8
    # A long arrow passes the boxes between its ends in a lane of this width. Its label stands in the lane next to the box that it leaves.
    LANE = 0.7
    TIP = 0.3
    # How far an arrow that leads back to its own box stands out from it.
    LOOP = 0.9
    Arrow = Data.define(:from, :to, :label)
    Plan = Data.define(:down, :size, :box, :height, :gaps, :space, :lanes, :start, :title, :loops, :width, :total)

    module_function

    def render(table, variant, active, room = WIDTH, list = nil)
      rows = table.css("tbody tr").map { |row| row.css("td").to_a }
      yield "use two or three columns: from, to and an optional label" unless table.css("thead th").count.between?(2, 3)
      ends = rows.map { |cells| cells.take(2).map { |cell| name(cell) } }
      yield "write one row for each arrow" if rows.empty?
      gap = ends.index { |pair| pair.any?(&:empty?) }
      yield "name both ends of the arrow in row #{gap + 1}" if gap
      again = ends.each_index.find { |index| ends.index(ends.fetch(index)) != index }
      yield "remove row #{again + 1}, which repeats the arrow in row #{ends.index(ends.fetch(again)).to_i + 1}" if again
      yield "use variant=#{VARIANTS.join(' or variant=')}" if variant && !VARIANTS.include?(variant)

      cells = ends.flatten.zip(rows.flat_map { |row| row.take(2) }).uniq(&:first) #: Array[[String, Nokogiri::XML::Node]]
      names = cells.map(&:last)
      yield "use at most #{BOXES} boxes" if names.size > BOXES
      numbers = cells.map(&:first).each_with_index.to_h
      arrows = rows.zip(ends).map { |row, (from, to)| Arrow.new(numbers.fetch(from), numbers.fetch(to), row[2]) }
      current = numbers.find { |label, index| active == (index + 1).to_s || label.tr("\n", " ").casecmp?(active) }&.last if active
      yield "set active to a number from 1 through #{names.size} or to a label: #{numbers.keys.map { |label| label.tr("\n", " ") }.join(', ')}" if active && !current

      loops, arrows = arrows.partition { |arrow| arrow.from == arrow.to }
      ranks, chains = lanes(names.size, arrows)
      ranks = sort(ranks, chains)
      groups = list ? groups(list, numbers) { |help| yield help } : [] #: Array[Groups::Block]
      ranks, blocks = Groups.arrange(ranks, chains, groups) if groups.any?
      lanes = arrows.zip(chains).to_h { |arrow, chain| [chain.to_a.fetch(chain.to_a.first == arrow.from ? 1 : -2), arrow] }.reject { |box, _| box < names.size }
      plan = choose(numbers.keys, arrows, lanes, ranks, variant, room, blocks, loops)
      draw(names, arrows, chains, ranks, place(ranks, chains, names.size, plan, blocks), plan, current, room, groups, loops)
    end

    # Reads a nested list with the names of the groups and of their boxes.
    def groups(list, numbers)
      known = numbers.transform_keys { |label| label.tr("\n", " ") }
      used = [] #: Array[Integer]
      list.xpath("./*/li").map do |item|
        title = item.xpath("./node()[not(self::ul or self::ol)]").map(&:to_s).join.strip.gsub(%r{\A<p>|</p>\z}, "")
        boxes = item.xpath("./*[self::ul or self::ol]/li").map do |box|
          label = name(box).tr("\n", " ")
          number = known[label] || yield("name boxes of the table in the groups, unlike '#{label[0, 30]}'")
          yield "put '#{label}' in one group" if used.include?(number)
          used << number
          number
        end
        yield "below the table, write a list with a name for each group and a nested list of its boxes" if title.empty? || boxes.empty?
        Groups::Block.new(title, boxes)
      end
    end

    # The text of a cell, with its line breaks.
    def name(cell) = cell.xpath(".//text() | .//br").map { |node| node.name == "br" ? "\n" : node.text }.join.strip.gsub(/\s*\n\s*/, "\n")

    # The width of a label with the space around it, or zero.
    def length(arrow, size)
      width = LineChart.width(arrow.label&.text.to_s.strip)
      width.zero? ? 0.0 : (width * small(size)) + 0.8
    end

    # Labels are smaller than the text in the boxes, but they do not shrink with it.
    def small(size) = [0.8 / size, 1.0].min.to_f

    # Puts each box behind the boxes that lead to it, and gives an arrow a lane in each rank that it passes.
    def lanes(count, arrows)
      back = backward(count, arrows)
      links = arrows.map { |arrow| back.include?(arrow) ? [arrow.to, arrow.from] : [arrow.from, arrow.to] } #: Array[[Integer, Integer]]
      ranks = Array.new(count, 0)
      count.times { links.each { |from, to| ranks[to] = [ranks.fetch(to), ranks.fetch(from) + 1].max } }
      # A box that nothing leads to stands next to the first box that it leads to.
      (0...count).each do |box|
        nexts = links.select { |from, _| from == box }.map { |_, to| ranks.fetch(to) }
        ranks[box] = nexts.min.to_i - 1 if nexts.any? && links.none? { |_, to| to == box }
      end
      layers = Array.new(ranks.max.to_i + 1) { |rank| (0...count).select { |box| ranks.fetch(box) == rank } }
      lane = count - 1
      chains = links.map do |from, to|
        middle = ((ranks.fetch(from) + 1)...ranks.fetch(to)).map { |rank| layers.fetch(rank).push(lane += 1).fetch(-1) }
        [from, *middle, to]
      end
      [layers, chains]
    end

    # The arrows that close a loop.
    def backward(count, arrows)
      state = {} #: Hash[Integer, Symbol]
      found = [] #: Array[Arrow]
      visit = lambda do |box|
        state[box] = :open
        arrows.each do |arrow|
          next unless arrow.from == box

          if state[arrow.to] == :open then found << arrow
          elsif !state[arrow.to] then visit.call(arrow.to)
          end
        end
        state[box] = :done
      end
      starts = (0...count).sort_by { |box| arrows.any? { |arrow| arrow.to == box } ? 1 : 0 }
      starts.each { |box| visit.call(box) unless state[box] }
      found
    end

    # Moves boxes next to the boxes that they are connected to, and keeps the order with the fewest crossings.
    def sort(ranks, chains)
      pairs = links(chains)
      best = ranks
      fewest = crossings(ranks, pairs)
      8.times do |turn|
        break if fewest.zero?

        order = turn.even? ? (1...ranks.size).to_a : (0...(ranks.size - 1)).to_a.reverse
        ranks = ranks.dup
        order.each do |rank|
          other = ranks.fetch(turn.even? ? rank - 1 : rank + 1)
          ranks[rank] = ranks.fetch(rank).each_with_index.sort_by do |box, index|
            near = neighbors(pairs, box).filter_map { |item| other.index(item) }
            [near.empty? ? index.to_f : near.sum.fdiv(near.size), index]
          end.map(&:first)
        end
        count = crossings(ranks, pairs)
        best, fewest = ranks, count if count < fewest
      end
      best
    end

    def links(chains) = chains.flat_map { |chain| chain.zip(chain.drop(1)).filter_map { |from, to| [from, to] if to } }

    def neighbors(pairs, box) = pairs.filter_map { |from, to| from == box ? to : (from if to == box) }

    def crossings(ranks, pairs)
      ranks.each_cons(2).sum do |above, below|
        left, right = [above, below].map { |rank| rank.to_a.each_with_index.to_h }
        ends = pairs.filter_map { |from, to| [left[from], right[to]] if left&.key?(from) && right&.key?(to) } #: Array[[Integer, Integer]]
        ends.sum { |one| ends.count { |two| one.fetch(0) < two.fetch(0) && one.fetch(1) > two.fetch(1) } }
      end
    end

    # The narrowest box that keeps the longest word in one piece.
    def word(names) = names.map { |name| name.scan(/[[:ascii:]&&[^\s-]]+/).map { |part| LineChart.width(part.to_s) }.max.to_f }.max.to_f + PADDING

    # The largest text at which all boxes fit. From left to right looks best on a wide slide.
    def choose(names, arrows, lanes, ranks, variant, room, blocks = nil, loops = [])
      word = word(names)
      between = between(arrows, lanes, ranks)
      least = VARIANTS.to_h { |name| [name == "down", [word, 4.0, Groups.least(ranks, blocks || [], name == "down")].max.to_f] }
      plans = SIZES.lazy.flat_map { |size| (variant ? [variant] : VARIANTS).map { |name| plan(names, arrows, lanes, ranks, between, name == "down", size, least.fetch(name == "down").clamp(BOX, LONGEST), room / size, blocks, loops) } }
      plans.find { |item| item.box >= least.fetch(item.down) && item.total <= HEIGHT / item.size } || plans.max_by { |item| [item.box * item.size, 5].min - (item.total * item.size / HEIGHT) } || raise
    end

    # Returns the arrows whose labels need room in each gap between two ranks. A label in a lane can reach into the gaps on both sides.
    def between(arrows, lanes, ranks)
      places = ranks.each_with_index.flat_map { |rank, index| rank.map { |box| [box, index] } }.to_h
      gaps = arrows.map do |arrow|
        lane = lanes.key(arrow)
        lane ? [places.fetch(lane) - 1, places.fetch(lane)] : [[places.fetch(arrow.from), places.fetch(arrow.to)].min]
      end
      Array.new(ranks.size - 1) { |index| arrows.zip(gaps).filter_map { |arrow, near| arrow if near.to_a.include?(index) } }
    end

    def plan(names, arrows, lanes, ranks, between, down, size, most, room, blocks = nil, loops = [])
      label = arrows.map { |arrow| length(arrow, size) }.max.to_f
      gaps = between.map do |list|
        longest = list.map { |arrow| length(arrow, size) }.max.to_f
        gap = if longest.zero? then down ? 1.6 : 2.2
              else down ? 2.4 : [longest + 1.8, 10.0].min.to_f
              end
        blocks ? gap + Groups::PAD : gap
      end #: Array[Float]
      # The frames also need room before the first and after the last boxes.
      start = blocks ? Groups::PAD : 0.0
      fixed = gaps.sum(blocks ? start + Groups::PAD : 0.0) #: Float
      lanes = ranks.flatten.reject { |box| box < names.size }.to_h do |lane|
        [lane, down ? [lanes[lane]&.then { |arrow| length(arrow, size) }.to_f, LANE].max.to_f : (label.zero? ? LANE : 1.2)]
      end
      counts = ranks.map { |rank| rank.count { |box| box < names.size } }
      # A box stays in the middle of its place, so a loop takes the same room on both sides of it.
      loops = loops.to_h { |arrow| [arrow.from, LOOP + (down || length(arrow, size).zero? ? length(arrow, size) : small(size) * 1.2)] }
      taken = ranks.map { |rank| rank.sum(0.0) { |box| lanes.fetch(box) { loops.fetch(box, 0.0) * 2 } } }
      fit = ->(space) { ranks.each_index.map { |index| (room - taken.fetch(index) - ((ranks.fetch(index).size - 1) * space)) / [counts.fetch(index), 1].max }.min.to_f.clamp(1.0, most) } #: ^(Float) -> Float
      space = SPACE
      box = down ? fit.call(space) : ((room - fixed) / ranks.size).clamp(1.0, most)
      # Labels stand half as far apart as the boxes that they lead to.
      if down && arrows.group_by(&:from).any? { |_, list| list.count { |arrow| length(arrow, size).positive? } > 1 }
        space = ((label * 2) - box).clamp(SPACE, 6.0)
        box = fit.call(space)
      end
      extent = ->(width, before) { Groups.extent(ranks, blocks || [], ->(item) { lanes.fetch(item) { width + (loops.fetch(item, 0.0) * 2) } }, space, Groups::PAD + before) } #: ^(Float, Float) -> Float
      box = (1..20).map { |part| (box * part / 20).to_f }.reverse.find { |width| extent.call(width, 0.0) <= room } || 1.0 if blocks && down
      title = blocks ? Groups.title(size, Groups.lines(ranks, blocks, down, size, box, space, gaps)) : 0.0
      if down
        gaps = gaps.map { |gap| gap + title }
        start += title
        fixed += title * ranks.size
      end
      lines = names.map { |name| name.split("\n").sum { |line| (LineChart.width(line) / [box - PADDING, 1].max).ceil } }.max.to_i
      height = (lines * 1.25) + 0.9
      across = ranks.each_index.map { |index| (counts.fetch(index) * (down ? box : height)) + taken.fetch(index) + ((ranks.fetch(index).size - 1) * space) }.max.to_f
      across = down ? extent.call(box, 0.0) : extent.call(height, title) if blocks
      along = (ranks.size * (down ? height : box)) + fixed
      Plan.new(down:, size:, box:, height:, gaps:, space:, lanes:, start:, title:, loops:, width: down ? across : along, total: down ? along : across)
    end

    # Returns the center of each box and lane across the direction of the arrows. Connected boxes line up where there is room.
    def place(ranks, chains, count, plan, blocks = nil)
      pairs = links(chains)
      size = ->(box) { box < count ? (plan.down ? plan.box : plan.height) + (plan.loops.fetch(box, 0.0) * 2) : plan.lanes.fetch(box) } #: ^(Integer) -> Float
      all = plan.down ? plan.width : plan.total
      return Groups.place(ranks, blocks, chains, size, plan.space, all, Groups::PAD + (plan.down ? 0.0 : plan.title)) if blocks

      centers = {} #: Hash[Integer, Float]
      ranks.each do |rank|
        start = (all - rank.sum(0.0) { |box| size.call(box) } - ((rank.size - 1) * plan.space)).to_f / 2
        rank.each do |box|
          centers[box] = start + (size.call(box) / 2)
          start += size.call(box) + plan.space
        end
      end
      # Each turn lines the boxes up with those on one side. The straightest result wins.
      best = centers
      bend = ->(spots) { pairs.sum { |from, to| (spots.fetch(from) - spots.fetch(to))**2 }.round(6) }
      targets, sources = pairs.group_by(&:first), pairs.group_by(&:last)
      6.times do |turn|
        (turn.odd? ? ranks : ranks.reverse).each do |rank|
          wishes = rank.map do |box|
            near = turn.odd? ? sources[box].to_a.map(&:first) : targets[box].to_a.map(&:last)
            near.empty? ? centers.fetch(box) : near.sum { |item| centers.fetch(item) } / near.size
          end
          settle(rank, wishes, size, all, plan.space).each { |box, center| centers[box] = center }
        end
        best = centers.dup if turn.zero? || bend.call(centers) <= bend.call(best)
      end
      best
    end

    # Keeps the order and the space between the boxes, and spreads what is left of the wishes on both sides.
    def settle(rank, wishes, size, all, space)
      # The distance of each center from the first one when all boxes stand as close as they can.
      packed = [0.0]
      links([rank]).each { |a, b| packed << (packed.fetch(-1) + ((size.call(a) + size.call(b)) / 2) + space) }
      free = wishes.zip(packed).map { |wish, offset| wish - offset.to_f }
      low = free.each_index.map { |index| free.take(index + 1).max.to_f }
      high = free.each_index.map { |index| free.drop(index).min.to_f }
      first = size.call(rank.fetch(0)) / 2
      last = all - (size.call(rank.fetch(-1)) / 2) - packed.fetch(-1)
      rank.each_with_index.map { |box, index| [box, ((low.fetch(index) + high.fetch(index)) / 2).clamp(first, [first, last].max) + packed.fetch(index)] }
    end

    # Moves the labels in a gap apart. Where two arrows cross, each label stands on the side of the box that its arrow leaves.
    def spread(arrows, chains, centers, plan)
      # The labels of two opposite arrows stand on both sides of their line and move together.
      pairs = arrows.each_index.select { |index| chains.fetch(index).size == 2 && length(arrows.fetch(index), plan.size).positive? }.group_by { |index| chains.fetch(index) }.values.to_h { |list| [list.fetch(0), list] }
      size = lambda do |index|
        next pairs.fetch(index).map { |item| length(arrows.fetch(item), plan.size) }.max.to_f if plan.down

        small(plan.size) * (twin?(arrows, arrows.fetch(index)) ? 2.52 : 1.2)
      end #: ^(Integer) -> Float
      middle = ->(index) { chains.fetch(index).sum(0.0) { |box| centers.fetch(box) } / 2 } #: ^(Integer) -> Float
      places = pairs.keys.group_by { |index| yield chains.fetch(index).fetch(0) }.values.flat_map do |list|
        list = list.sort_by { |index| [middle.call(index).round(6), centers.fetch(arrows.fetch(index).from)] }
        settle(list, list.map(&middle), size, plan.down ? plan.width : plan.total, 0.0)
      end
      places.flat_map { |index, place| pairs.fetch(index).map { |item| [item, place] } }.to_h
    end

    def twin?(arrows, arrow) = arrows.any? { |other| other.from == arrow.to && other.to == arrow.from }

    def draw(names, arrows, chains, ranks, centers, plan, current, room, groups = [], loops = [])
      long, wide = plan.down ? [plan.total, plan.width] : [plan.width, plan.total]
      depth = plan.down ? plan.height : plan.box
      starts = ranks.each_with_index.flat_map { |rank, index| rank.map { |box| [box, plan.start + (index * depth) + plan.gaps.take(index).sum(0.0)] } }.to_h
      # A point along and across the direction of the arrows, as percentages from the left and the top.
      point = lambda do |along, across|
        spot = [(along * 100 / long).round(2), (across * 100 / wide).round(2)]
        plan.down ? spot.reverse : spot
      end
      boxes = names.each_with_index.map do |cell, box|
        left, top = point.call(starts.fetch(box), centers.fetch(box) - ((plan.down ? plan.box : plan.height) / 2))
        %(<div class="suada-box" style="left: #{left}%; top: #{top}%"#{' aria-current="step"' if box == current}><span>#{cell.children.to_s.strip}</span></div>)
      end
      half = (plan.down ? plan.box : plan.height) / 2
      frames = groups.map do |group|
        above = plan.down ? [plan.title, 0.0] : [0.0, plan.title]
        near = [starts, centers.to_h { |box, center| [box, center - half - plan.loops.fetch(box, 0.0)] }].zip(above).map { |places, extra| places.values_at(*group.items).compact.min.to_f - Groups::PAD - extra }
        far = [starts.transform_values { |start| start + depth }, centers.to_h { |box, center| [box, center + half + plan.loops.fetch(box, 0.0)] }].map { |places| places.values_at(*group.items).compact.max.to_f + Groups::PAD }
        (left, top), (right, bottom) = [near, far].map { |along, across| point.call(along.to_f, across.to_f) }
        wrap = "; max-width: calc(#{(right - left).round(2)}% - 1.2em); white-space: normal" if plan.title > Groups.title(plan.size)
        [%(<div class="suada-group" style="left: #{left}%; top: #{top}%; width: #{(right - left).round(2)}%; height: #{(bottom - top).round(2)}%"></div>), %(<span class="suada-group-title" style="left: #{left}%; top: #{top}%#{wrap}">#{group.title}</span>)]
      end
      places = spread(arrows, chains, centers, plan) { |box| starts.fetch(box) }
      marks = arrows.zip(chains).each_with_index.map do |(arrow, chain), index|
        chain ||= [] #: Array[Integer]
        back = chain.first != arrow.from
        twin = twin?(arrows, arrow)
        line = links([chain]).map do |from, to|
          a, b = starts.fetch(from) + depth, starts.fetch(to)
          # The line ends inside the arrowhead, which is narrower than the line at its tip.
          a += TIP if (back || twin) && from == chain.first
          b -= TIP if (!back || twin) && to == chain.last
          # The line is straight where it enters a frame, below the title.
          turn = b - plan.start
          middle = (a + turn) / 2
          start, first, second, finish = [[a, from], [middle, from], [middle, to], [turn, to]].map { |along, box| point.call(along, centers.fetch(box)).join(" ") }
          "#{from == chain.first ? 'M' : 'L'}#{start}C#{first} #{second} #{finish}#{"L#{point.call(b, centers.fetch(to)).join(' ')}" if turn < b}"
        end.join
        tip = back ? point.call(starts.fetch(arrow.to) + depth, centers.fetch(arrow.to)) : point.call(starts.fetch(arrow.to), centers.fetch(arrow.to))
        name = arrow.label&.children.to_s.strip
        unless name.empty?
          near = chain.fetch(back ? -2 : 1)
          spot = if chain.size > 2 then point.call(starts.fetch(near) + (depth / 2), centers.fetch(near))
                 else point.call((starts.fetch(chain.fetch(0)) + depth + starts.fetch(chain.fetch(1)) - plan.start) / 2, places.fetch(index) { (centers.fetch(arrow.from) + centers.fetch(arrow.to)) / 2 })
                 end
          text = %(<span class="suada-label"#{%( data-side="#{back ? 'after' : 'before'}") if twin && chain.size == 2} style="left: #{spot[0]}%; top: #{spot[1]}%">#{name}</span>)
        end
        [%(<path d="#{line}"/>), %(<svg class="suada-tip" data-back="#{back}" viewBox="0 0 10 10" style="left: #{tip[0]}%; top: #{tip[1]}%"><path d="M0 0L10 5L0 10Z"/></svg>#{text})]
      end
      # A loop starts and ends on the top of its box, or on the right side in a chart that runs down.
      marks += loops.map do |arrow|
        middle = starts.fetch(arrow.from) + (depth / 2)
        side = centers.fetch(arrow.from) + (plan.down ? half : -half)
        away = ->(distance) { side + (plan.down ? distance : -distance) } #: ^(Float) -> Float
        spots = [[0.6, 0.0], [1.0, LOOP * 1.2], [-1.0, LOOP * 1.2], [-0.6, TIP]].map { |along, distance| point.call(middle + along.to_f, away.call(distance.to_f)).join(" ") }
        tip = point.call(middle - 0.6, side)
        name = arrow.label&.children.to_s.strip
        spot = point.call(middle, away.call(LOOP + (plan.down ? length(arrow, plan.size) / 2 : small(plan.size) * 0.6)))
        text = %(<span class="suada-label" style="left: #{spot[0]}%; top: #{spot[1]}%">#{name}</span>) unless name.empty?
        [%(<path d="M#{spots[0]}C#{spots.drop(1).join(' ')}"/>), %(<svg class="suada-tip" data-loop viewBox="0 0 10 10" style="left: #{tip[0]}%; top: #{tip[1]}%"><path d="M0 0L10 5L0 10Z"/></svg>#{text})]
      end
      # A theme can have larger text than the room above assumes, so the text also has a limit in pixels.
      limit = [room / plan.width, HEIGHT / plan.total].min.to_f.clamp(plan.size, 9) * 32
      # In a narrower place the text shrinks with the boxes, once the spare space inside them is used up.
      narrow = plan.width * (word(names.map { |cell| name(cell) }) / plan.box).clamp(0.9, 1.0)
      style = "--suada-size: min(#{plan.size}em, #{limit.round(1)}px, #{(100 / narrow).round(2)}cqi); --suada-small: #{small(plan.size).round(2)}em; --suada-width: #{plan.width.round(2)}em; --suada-height: #{plan.total.round(2)}em; " \
              "--suada-box: #{(plan.box * 100 / plan.width).round(2)}%; --suada-row: #{(plan.height * 100 / plan.total).round(2)}%"
      <<~HTML.delete("\n")
        <div class="suada-flow" aria-hidden="true" data-direction="#{plan.down ? 'down' : 'right'}" style="#{style}">
        #{frames.map(&:first).join}<svg class="suada-arrows" viewBox="0 0 100 100" preserveAspectRatio="none">#{marks.map(&:first).join}</svg>
        #{frames.map(&:last).join}#{marks.map(&:last).join}#{boxes.join}
        </div>
      HTML
    end
  end
end

require_relative "flowchart_groups"
