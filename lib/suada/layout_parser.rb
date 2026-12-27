# frozen_string_literal: true

require "nokogiri"
require_relative "slot_contract"
require_relative "layout"
require_relative "attributes"
require_relative "asset_resolver"

module Suada
  module LayoutParser
    ACTIVE_ELEMENTS = "script, iframe, object, embed, link, base, meta".freeze
    ACTIVE_URLS = %w[href src action formaction].freeze

    module_function

    def parse(name:, html:, file:, aliases: {})
      doc = Nokogiri::HTML5.fragment(html)
      partials = {} #: Layout::partials
      if doc.at_css("suada-include")
        origin = File.realpath(file)
        root = File.dirname(origin)
        partials[File.expand_path(file)] = [origin, html]
        expand_partials(doc, origin, root, [origin], partials)
      end
      roots = doc.children.reject { |node| node.comment? || (node.text? && node.text.strip.empty?) }
      section = roots.first
      unless roots.one? && section && section.name == "section" && doc.css("section").one?
        raise BuildError.new(kind: :layout, file:, line: roots.first&.line || 1,
                             message: "layout must have exactly one section at its root",
                             help: "wrap the layout in a single <section> element")
      end
      active_node = doc.at_css(ACTIVE_ELEMENTS) || doc.css("*").find do |node|
        node.attribute_nodes.any? do |attr|
          attr.name.start_with?("on", "data-ruby-") || attr.name == "srcdoc" ||
            (ACTIVE_URLS.include?(attr.name) && attr.value.gsub(/[[:space:][:cntrl:]]+/, "").match?(/\A(?:javascript|vbscript):/i))
        end
      end
      if active_node
        raise BuildError.new(kind: :layout, file:, line: active_node.line, message: "layout contains active HTML",
                             help: "remove scripts, handlers, embeds, executable URLs, and reserved Ruby runtime attributes")
      end
      priority = section["data-priority"]
      if priority && !/\A-?[0-9]+\z/.match?(priority)
        raise BuildError.new(kind: :layout, file:, line: section.line, message: "layout priority must be an integer",
                             help: "remove data-priority or give it an integer value")
      end
      doc.css("[data-bind]").each do |node|
        next if Layout::BINDINGS.include?(node["data-bind"].to_s) && node != section && node.name != "slot" && !node.at_css("slot")

        raise BuildError.new(kind: :layout, file:, line: node.line, message: "invalid value binding '#{node['data-bind']}'",
                             help: "bind #{Layout::BINDINGS.join(', ')} on an element outside the slide root and slots")
      end

      template(name, html, file, section, partials, aliases:)
    end

    def template(name, html, file, section, partials = Layout::EMPTY_PARTIALS, aliases: {})
      slots = {} #: Hash[String, SlotContract]
      section.css("slot").each do |node|
        slot = contract(node, file, aliases)
        if slots.key?(slot.name) || node.ancestors.any? { |parent| parent.name == "slot" }
          raise BuildError.new(kind: :layout, file:, line: node.line, message: "duplicate or nested slot '#{slot.name}'",
                               help: "give each slot a unique name and place it outside other slots")
        end
        slots[slot.name] = slot
      end
      keys = [] #: Array[String]
      ([section] + section.css("[data-k]").to_a).each do |node|
        next unless node.key?("data-k")
        key = node["data-k"]
        unless key && Attributes::KEY.match?(key) && !keys.include?(key) && node.name != "slot" &&
               node.ancestors.none? { |parent| parent.name == "slot" }
          raise BuildError.new(kind: :layout, file:, line: node.line, message: "invalid or duplicate layout key '#{key}'",
                               help: "use unique lowercase keys on elements outside slots")
        end
        keys << key
      end
      Layout.new(name:, html: html.freeze, slots: slots.freeze, file:, keys: keys.freeze, section:, partials: partials.freeze)
    end

    def expand_partials(doc, file, root, chain, partials)
      doc.css("suada-include").each do |node|
        src = node["src"].to_s
        requested = File.absolute_path(src, File.dirname(file))
        resolved = resolve_partial(requested, root, file, node.line)
        if chain.include?(resolved)
          raise BuildError.new(kind: :layout, file:, line: node.line, message: "circular layout partial '#{src}'",
                               help: "remove the include cycle")
        end

        html = AssetResolver.read(resolved).freeze
        partials[requested] = [resolved, html]
        fragment = Nokogiri::HTML5.fragment(html)
        expand_partials(fragment, resolved, root, [*chain, resolved], partials)
        node.replace(fragment.to_html)
      end
    end

    def resolve_partial(requested, root, file, line)
      prefix = root.end_with?(File::SEPARATOR) ? root : root + File::SEPARATOR
      if requested.start_with?(prefix) && File.extname(requested).downcase == ".html"
        resolved = File.realpath(requested)
        return resolved if resolved.start_with?(prefix) && File.extname(resolved).downcase == ".html" && File.file?(resolved)
      end
      raise BuildError.new(kind: :layout, file:, line:, message: "layout partial is outside the layout directory or is not HTML",
                           help: "include an HTML file inside the layout directory")
    rescue SystemCallError => e
      raise BuildError.new(kind: :layout, file: requested, message: Hint.system(e), help: "check the layout partial path")
    end

    def contract(node, file, aliases)
      name, accepts, raw_arity = %w[name accepts arity].map { |attr| node[attr] }
      names = accepts.to_s.split
      types = names.filter_map { |type| aliases[type]&.base || ACCEPTS.keys.find { |candidate| candidate.to_s == type } }
      arity = Arity.parse(raw_arity.to_s)
      unless name && Attributes::KEY.match?(name) && !types.empty? && types.size == names.size && arity
        raise BuildError.new(kind: :layout, code: "SU0301", file:, line: node.line,
                             message: "invalid slot contract (name=#{name.inspect}, accepts=#{accepts.inspect}, arity=#{raw_arity.inspect})",
                             help: "use a name matching [a-z0-9-]+, one or more types (#{ACCEPTS.keys.join(', ')}), and arity n, n..m, or n..* between 0 and 99")
      end

      if names.any? { |type| aliases.key?(type) }
        rules = names.zip(types).map { |type, base| aliases.fetch(type) { Plugins::SlotType.new(base || raise, nil) } }
      end
      types.uniq!
      SlotContract.new(name:, accepts: types.one? ? types.fetch(0) : types.freeze, arity:, line: node.line, rules:, label: (names.join(" ") if rules))
    end
  end
end
