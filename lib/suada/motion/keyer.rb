# frozen_string_literal: true

require_relative "diff"

module Suada
  module Motion
    class Keyer
      # One traversal finds every node that apply reads. Most slides contain few of them.
      MARKED = ".//*[@data-k or @data-from or @data-suada-glyphs or @data-morph or @data-mark or @data-tone or @data-on " \
               "or @data-suada-line or local-name()='math']"

      attr_reader :keys, :tones

      attr_reader :previous_blocks, :previous_units, :previous_named

      def initialize(path, previous: nil, preview: false, missing_previous: false)
        @path = path
        @keys = {}
        @tones = []
        @preview = preview
        @missing_previous = missing_previous
        @previous_blocks = previous ? previous.previous_blocks : []
        @previous_units = previous ? previous.previous_units : []
        @previous_named = previous ? previous.previous_named : {}
        @history = {}
      end

      # Only these values can affect the first morph of the next slide.
      def continuity
        @continuity ||= [
          @previous_units.map { |node| [signature(node), node["data-k"]] },
          @previous_named.keys.sort,
          @previous_blocks.map do |node|
            [node["data-k"], node["data-plate-key"], Glyphs.block_group(node, :slot), node.text, Glyphs.glyph_keys(node)]
          end
        ]
      end

      def apply(root, frame, transition)
        @continuity = nil
        slide, step = frame.source, frame.step
        if step.number == 1
          @history.clear
          @previous_named = {} unless transition == "morph"
        end
        marked = root.xpath(MARKED).to_a
        # @type var named: Hash[String, _Node]
        named = {}
        [root, *marked].each do |node|
          key = node["data-k"]
          next unless key
          if named.key?(key)
            fail_at(frame, node, "duplicate key '#{key}' in step #{step.number}", "use a unique key for each element")
          end
          named[key] = node
        end
        @keys[slide.key] = @keys.fetch(slide.key, []) | named.keys

        math_keys(marked.select { |node| node.name == "math" })
        units = automatic_units(root)
        if transition == "morph"
          Diff.pairs(@previous_units.map { |n| signature(n) }, units.map { |n| signature(n) }).each do |a, b|
            units[b]["data-k"] = @previous_units[a]["data-k"].to_s
          end
        end
        units.each_with_index { |node, i| node["data-k"] ||= "~#{slide.number}.#{step.number}.#{i + 1}" }

        # @type var origins: Hash[_Node, _Node]
        origins = {}
        marked.each do |node|
          next unless node.key?("data-from")

          key = node["data-from"].to_s
          if @previous_named.key?(key)
            origins[node] = @previous_named.fetch(key)
          elsif @history.key?(key)
            number, origins[node] = @history.fetch(key)
            node["data-from-step"] = number.to_s
          elsif @missing_previous && step.number == 1
            # The preceding slide failed. Its origins cannot be validated until it compiles.
            next
          else
            fail_at(frame, node, "from='#{key}' refers to no element in the previous step",
                    "give the source element the key '#{key}' in an earlier step, or remove from")
          end
        end
        blocks = marked.select { |node| node.key?("data-suada-glyphs") || node["data-morph"] == "text" }
        if blocks.sum { |block| block.text.each_grapheme_cluster.count } > 5000
          fail_at(frame, blocks.last, "step #{step.number} exceeds 5000 glyphs", "split the slide into smaller steps")
        end
        blocks.each { |block| Glyphs.render_text(block) if block["data-morph"] == "text" }
        Glyphs.assign(blocks, transition == "morph" ? @previous_blocks : [], origins, frame, @path)
        marked.each do |call|
          next unless call.classes.include?("suada-call")

          call["data-on"].to_s.split.each do |target|
            next if named.key?(target)
            fail_at(frame, call, "call target '#{target}' is not in this step", "use an explicit key present in this step")
          end
        end
        @tones |= marked.flat_map { |n| [n["data-mark"], n["data-tone"]].compact }
        named.each { |key, node| @history[key] = [step.number, node] }
        @previous_blocks = blocks
        @previous_units = units
        @previous_named = named
        marked.each { |node| node.remove_attribute("data-suada-line") } unless @preview
      end

      private

      def math_keys(formulas)
        formulas.each_with_index do |math, index|
          counts = Hash.new(0) #: Hash[String, Integer]
          # Prefer bases and scripts, so both powers keep their letters when a product appears between them.
          scripted = math.css("msub > mi, msup > mi, msubsup > mi, msub > mn, msup > mn, msubsup > mn").to_a
          tokens = math.css("mi,mo,mn").to_a
          (scripted | tokens).each do |node|
            token = "#{node.name}.#{node.text.codepoints.map(&:to_s).join('-')}"
            counts[token] += 1
            node["data-k"] = "~math.#{index + 1}.#{token}.#{counts.fetch(token)}"
          end
        end
      end

      def automatic_units(root)
        candidates = root.css("h1,h2,h3,h4,h5,h6,p,li,blockquote,.markdown-alert,table,pre,img,span[class],[data-suada-line]")
        # The candidates arrive in document order. Once selected, an outer item moves its entire subtree.
        # @type var selected: Set[_Node]
        selected = Set.new
        candidates.each do |node|
          next if node.key?("data-k") || node.key?("data-suada-glyphs") || node.classes.include?("suada-g")
          ancestors = node.ancestors
          next if ancestors.any? { |parent| selected.include?(parent) || (parent.element? && (parent.key?("data-k") || parent.key?("data-suada-glyphs"))) }
          next if node.at_css("[data-k], [data-suada-line]")
          next if node.name == "span" && !slot?(node) && !node.key?("data-suada-line")

          selected << node if node.key?("data-suada-line") || slot?(node) || ancestors.any? { |parent| slot?(parent) }
        end
        selected.to_a
      end

      def slot?(node)
        node.element? && node.classes.any? { |name| name.start_with?("slot-") }
      end

      def signature(node)
        [node.name, node.text.split.join(" "), node["src"]]
      end

      def fail_at(frame, node, message, help)
        raise BuildError.for_frame(frame, @path, :motion, (node["data-suada-line"] || frame.step.line).to_i, message, help)
      end
    end
  end
end
