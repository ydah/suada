# frozen_string_literal: true

module Suada
  module Motion
    module Diff
      # Myers' frontier stores the furthest x reachable on each diagonal at edit distance d.
      def self.pairs(a, b)
        return [] if a.empty? || b.empty? || !a.intersect?(b)

        frontier = [0]
        # @type var history: Array[String]
        history = []
        d = 0
        loop do
          next_frontier = Array.new(d + 1, 0)
          (0..d).each do |i|
            k = (2 * i) - d
            x = if i.zero? || (i < d && frontier[i - 1] < frontier[i])
                  frontier[i]
                else
                  frontier[i - 1] + 1
                end
            y = x - k
            while x < a.size && y < b.size && a[x] == b[y]
              x += 1
              y += 1
            end
            next_frontier[i] = x
            return backtrack(history, x, y) if x == a.size && y == b.size
          end
          history << next_frontier.pack("L*")
          frontier = next_frontier
          d += 1
        end
      end

      def self.backtrack(history, x, y)
        # @type var pairs: pairs
        pairs = []
        history.size.downto(1) do |d|
          frontier = history[d - 1].unpack("L*") #: Array[Integer]
          i = (x - y + d) / 2
          down = i.zero? || (i < d && frontier[i - 1] < frontier[i])
          previous_x = down ? frontier[i] : frontier[i - 1]
          previous_y = previous_x - (x - y + (down ? 1 : -1))
          while x > previous_x && y > previous_y
            pairs << [x -= 1, y -= 1]
          end
          x, y = previous_x, previous_y
        end
        pairs << [x -= 1, y -= 1] while x.positive? && y.positive?
        pairs.reverse
      end
      private_class_method :backtrack
    end
  end
end
