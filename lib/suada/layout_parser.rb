# frozen_string_literal: true

require "nokogiri"
require_relative "slot_contract"

module Suada
  module LayoutParser
    module_function

    def parse(name:, html:, file:)
      doc = Nokogiri::HTML5.fragment(html)
      roots = doc.children.reject { |node| node.comment? || (node.text? && node.text.strip.empty?) }
      unless roots.one? && roots.first.name == "section" && doc.css("section").one?
        raise BuildError.new(kind: :layout, file:, line: roots.first&.line || 1,
                             message: "layout must have exactly one section at its root",
                             help: "wrap the layout in a single <section> element")
      end

      slots = {}
      doc.css("slot").each do |node|
        slot = contract(node, file)
        if slots.key?(slot.name) || node.ancestors.any? { |parent| parent.name == "slot" }
          raise BuildError.new(kind: :layout, file:, line: node.line, message: "duplicate or nested slot '#{slot.name}'",
                               help: "give each slot a unique name and place it outside other slots")
        end
        slots[slot.name] = slot
      end
      Layout.new(name:, html: html.freeze, slots: slots.freeze, file:)
    end

    def contract(node, file)
      name, accepts, arity = %w[name accepts arity].map { |attr| node[attr] }
      unless /\A[a-z0-9-]+\z/.match?(name) && ACCEPTS.key?(accepts&.to_sym) && Arity::RANGES.key?(arity)
        raise BuildError.new(kind: :layout, file:, line: node.line,
                             message: "invalid slot contract (name=#{name.inspect}, accepts=#{accepts.inspect}, arity=#{arity.inspect})",
                             help: "use a name matching [a-z0-9-]+, accepts: #{ACCEPTS.keys.join(', ')}, arity: #{Arity::RANGES.keys.join(', ')}")
      end
      SlotContract.new(name:, accepts: accepts.to_sym, arity: Arity.parse(arity), line: node.line)
    end
  end
end
