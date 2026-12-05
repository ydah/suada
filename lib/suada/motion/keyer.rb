# frozen_string_literal: true

require_relative "diff"

module Suada
  module Motion
    class Keyer
      attr_reader :keys, :tones

      def initialize(path)
        @path = path
        @keys = {}
        @tones = []
        @previous_blocks = []
        @previous_units = []
        @previous_named = {}
        @history = {}
      end

      def apply(root, frame, transition)
        slide, step = frame.source, frame.step
        if step.number == 1
          @history.clear
          @previous_named.clear unless transition == "morph"
        end
        # @type var named: Hash[String, _Node]
        named = {}
        ([root] + root.css("[data-k]").to_a).each do |node|
          key = node["data-k"]
          next unless key
          if named.key?(key)
            fail_at(frame, node, "duplicate key '#{key}' in step #{step.number}", "use a unique key for each element")
          end
          named[key] = node
        end
        @keys[slide.key] = @keys.fetch(slide.key, []) | named.keys

        units = automatic_units(root)
        if transition == "morph"
          Diff.pairs(@previous_units.map { |n| signature(n) }, units.map { |n| signature(n) }).each do |a, b|
            units[b]["data-k"] = @previous_units[a]["data-k"].to_s
          end
        end
        units.each_with_index { |node, i| node["data-k"] ||= "~#{slide.number}.#{step.number}.#{i + 1}" }

        # @type var origins: Hash[_Node, _Node]
        origins = {}
        root.css("[data-from]").each do |node|
          key = node["data-from"].to_s
          if @previous_named.key?(key)
            origins[node] = @previous_named.fetch(key)
          elsif @history.key?(key)
            number, origins[node] = @history.fetch(key)
            node["data-from-step"] = number.to_s
          else
            fail_at(frame, node, "from='#{key}' refers to no element in the previous step",
                    "give the source element the key '#{key}' in an earlier step, or remove from")
          end
        end
        blocks = root.css("[data-suada-glyphs]").to_a
        if blocks.sum { |block| block.text.each_grapheme_cluster.count } > 5000
          fail_at(frame, blocks.last, "step #{step.number} exceeds 5000 glyphs", "split the slide into smaller steps")
        end
        Glyphs.assign(blocks, transition == "morph" ? @previous_blocks : [], origins, frame, @path)
        root.css(".suada-call").each do |call|
          call["data-on"].to_s.split.each do |target|
            next if named.key?(target)
            fail_at(frame, call, "call target '#{target}' is not in this step", "use an explicit key present in this step")
          end
        end
        @tones |= root.css("[data-mark],[data-tone]").flat_map { |n| [n["data-mark"], n["data-tone"]].compact }
        named.each { |key, node| @history[key] = [step.number, node] }
        @previous_blocks = blocks
        @previous_units = units
        @previous_named = named
        root.css("[data-suada-line]").each { |node| node.remove_attribute("data-suada-line") }
      end

      private

      def automatic_units(root)
        candidates = root.css("h1,h2,h3,h4,h5,h6,p,li,blockquote,table,pre,img,span[class],[data-suada-line]")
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
        Checker.fail_slide!(frame, @path, :motion, (node["data-suada-line"] || frame.step.line).to_i, message, help)
      end
    end
  end
end
