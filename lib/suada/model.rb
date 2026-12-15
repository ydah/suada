# frozen_string_literal: true

require "json"
require "nokogiri"

module Suada
  module Model
    class Deck < Data.define(:version, :settings, :slides)
      def to_json(*_args)
        JSON.generate(version:, settings:, slides: slides.map(&:as_json))
      end
    end
    class Slide < Data.define(:key, :index, :section, :notes, :steps, :span)
      def as_json = to_h.merge(steps: steps.map(&:as_json), span: span.to_h)
    end
    class Step < Data.define(:number, :layout, :transition, :auto, :slots, :notes, :plan, :span)
      def as_json = to_h.merge(slots: slots.transform_values { |nodes| nodes.map(&:as_json) }, plan: plan.to_h, span: span.to_h)
    end
    class Node < Data.define(:id, :kind, :key, :text, :attrs, :children, :span)
      def as_json = to_h.merge(children: children.map(&:as_json), span: span.to_h)
    end
    Plan = Data.define(:persist, :enter, :exit, :derive)

    def self.from_rendered(rendered)
      previous = {} #: Hash[String, Nokogiri::XML::Node]
      sections = rendered.settings.fetch(:sections, [])
      slides = rendered.slides.map do |slide|
        notes = slide.speaker_notes.group_by(&:step)
        steps = slide.steps.map do |step|
          root = Nokogiri::HTML5.fragment(step.html).at_css("section") || raise
          current = key_nodes(root)
          motion = plan(step, step.transition == "morph" ? previous : {}, current, root["data-stagger"].to_i)
          previous = current
          file = rendered.files.fetch(slide.key, rendered.path)
          span = source_span(file, root, nil)
          content = slots(root, file, span, "#{slide.key}/#{step.number}")
          Step.new(step.number, step.layout, step.transition, step.auto, content,
                   notes.fetch(step.number, []).map(&:text).join("\n\n"), motion, span)
        end
        opening = steps.fetch(0)
        section = sections.find { |item| item.fetch("start") <= slide.index && slide.index <= item.fetch("end") }
        Slide.new(slide.key, slide.index, section&.fetch("name"), opening.notes, steps, opening.span)
      end
      settings = rendered.settings.reject { |key, _| %i[lines body_start_line].include?(key) }
      model = Deck.new("suada.model/1", settings, slides)
      rendered.plugins.hooks.fetch(:transform).each_key do |name|
        model = rendered.plugins.run(:transform, name, model)
        raise BuildError.plugin(rendered.path, nil, "transform '#{name}' must return a Model::Deck") unless model.is_a?(Deck)
      end
      model
    end

    def self.key_nodes(root)
      nodes = {} #: Hash[String, Nokogiri::XML::Node]
      [root, *root.css("[data-k], [data-plate-key]").to_a].each do |node|
        key = node["data-k"] || node["data-plate-key"]
        nodes[key] = node if key
      end
      nodes
    end

    def self.plan(step, before, current, stagger)
      persisted = current.keys & before.keys
      entrant = 0
      entered = (current.keys - before.keys).map do |key|
        node = current.fetch(key)
        effect = node["data-in"] || "fade"
        delay = node["data-delay"].to_i
        if step.transition == "morph" && effect != "none" && !node["data-from"]
          delay += stagger * entrant
          entrant += 1
        end
        { key:, in: effect, delay: } #: entered
      end
      derived = current.filter_map do |key, node|
        origin = node["data-from"]
        next unless origin

        from_step = node["data-from-step"]&.to_i || (step.number - 1 if step.number > 1)
        { key:, from: origin, fromStep: from_step } #: derivation
      end
      Plan.new(persisted, entered, before.keys - current.keys, derived)
    end

    def self.slots(root, path, fallback, prefix)
      grouped = {} #: Hash[String, Array[Node]]
      root.css("[class*='slot-']").each_with_index do |child, index|
        slot = slot_name(child)
        next unless slot
        next if child.ancestors.any? { |ancestor| ancestor.element? && slot_name(ancestor) }

        (grouped[slot] ||= []) << model_node(child, path, fallback, "#{prefix}/#{index + 1}")
      end
      grouped
    end

    def self.slot_name(node)
      node.classes.find { |name| name.start_with?("slot-") }&.delete_prefix("slot-")
    end

    def self.model_node(node, path, fallback, id)
      span = source_span(path, node, fallback.line)
      children = [] #: Array[Node]
      node.children.each_with_index do |child, index|
        children << model_node(child, path, span, "#{id}/#{index + 1}") if child.element?
      end
      attrs = node.attribute_nodes.to_h { |attribute| [attribute.name, attribute.value] }
      Node.new(id, node.name, node["data-k"], node.text, attrs, children, span)
    end

    def self.source_span(path, node, fallback)
      line = node["data-suada-source"] || node["data-suada-line"]
      Span.new(file: path, line: line ? line.to_i : fallback, column: nil, end_line: nil, end_column: nil)
    end
    private_class_method :key_nodes, :plan, :slots, :slot_name, :model_node, :source_span
  end

  def self.model(path = "deck.md", edition: nil)
    Model.from_rendered(Pipeline::Session.new(path, preview: true, edition:).compile)
  end
end
