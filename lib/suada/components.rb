# frozen_string_literal: true

require_relative "standard_components"
require_relative "structures"
require_relative "diagram"
require_relative "interactive"

module Suada
  class Components
    STYLES = {
      "standard_components" => StandardComponents::NAMES, "structures" => Structures::NAMES,
      "diagram" => Diagram::NAMES, "stopwatch" => %w[stopwatch], "interactive" => Interactive::NAMES
    }.freeze
    DOCUMENTS = %w[standard-components structures diagrams stopwatch].map { |name| File.expand_path("../../docs/#{name}.md", __dir__ || raise) }.freeze
    # The components that accept a variant but no style.
    VARIED = %w[bars flowchart tree traversal].freeze
    ELEMENTS = %w[div span p article aside header footer main nav section figure figcaption h1 h2 h3 h4 h5 h6
                  strong em b i small sub sup code pre kbd samp mark cite q blockquote ol ul li dl dt dd
                  table caption thead tbody tfoot tr th td br hr time details summary slot].freeze
    ATTRIBUTES = %w[class id role lang dir title data-k].freeze

    def self.reference = DOCUMENTS.map { |file| File.read(file, encoding: "UTF-8") }.join("\n")

    # The parts of the reference that describe a component. The headings inside its examples do not divide it.
    def self.help(name)
      fence = nil #: String?
      parts = reference.lines.slice_before do |line|
        mark = line[/\A(?:`{3,}|~{3,})/]
        if fence then fence = nil if line.start_with?(fence)
        elsif mark then fence = mark
        else next line.start_with?("#")
        end
        false
      end
      found = parts.map(&:join).select { |part| part.match?(/\{use=#{Regexp.escape(name)}[ }]/) }
      found.join.gsub(/\[([^\]]+)\]\([\w-]+\.md[^)]*\)/, '\1')
    end

    def initialize(deck, aliases = {})
      @aliases = aliases
      @deck = deck
      @layouts = {}
      @builtins = Set.new
    end

    def builtin?(name)
      return false unless STYLES.values.any? { |names| names.include?(name) }

      path = File.join(File.dirname(@deck), "components", "#{name}.html")
      !File.exist?(path) && !File.symlink?(path)
    end

    def assign(frame, groups = frame.assigned.values)
      groups.each do |items|
        items.each do |part|
          next unless part.is_a?(Fragment::Component)

          builtin = builtin?(part.name)
          allowed = builtin && (Diagram::NAMES.include?(part.name) || (VARIED.include?(part.name) && !part.style))
          if (part.variant || part.style) && !allowed
            raise BuildError.for_frame(frame, @deck, :parse, part.line, "only arrows and shapes accept variant and style, and #{VARIED.join(', ')} accept variant",
                                       "remove #{'variant and ' unless builtin && VARIED.include?(part.name)}style from '#{part.name}'")
          end
          if builtin
            @builtins << part.name
            assign(frame, [part.children])
            next
          end
          if part.active
            raise BuildError.for_frame(frame, @deck, :parse, part.line, "templates do not accept active", "remove active from the component")
          end
          layout = @layouts[part.name] ||= load_template(part, frame)
          step = Parser::Step.new(frame.step.number, part.line, part.children, [], {})
          child = Mapper.assign(frame.source, step, layout, @deck, nil)
          Checker.check_slide!(child, @deck)
          assign(child)
          frame.components[part] = child
        end
      end
    end

    def invalidate!
      changed = @layouts.reject! do |name, layout|
        path = resolve(name)
        !path || AssetResolver.read(path) != layout.html
      rescue BuildError
        true
      end
      overrides = @builtins.reject! { |name| !builtin?(name) }
      !changed.nil? || !overrides.nil?
    end

    private

    def resolve(name)
      # Resolve both the directory and file before reading a deck-provided name.
      root = File.join(File.realpath(File.dirname(@deck)), "components")
      return unless Attributes::KEY.match?(name) && File.realpath(root) == root

      path = File.realpath(File.join(root, "#{name}.html"))
      path if path.start_with?(root + File::SEPARATOR) && File.extname(path) == ".html" &&
              File.file?(path) && !File.identical?(path, @deck)
    rescue SystemCallError
      nil
    end

    def load_template(part, frame)
      name = part.name
      path = resolve(name)
      unless path
        help = "create components/#{name}.html in the deck directory"
        near = Hint.near(name, STYLES.values.flatten, help)
        near += ", or use one of: #{STYLES.values.flatten.join(', ')}" if near == help
        raise BuildError.for_frame(frame, @deck, :asset, part.line, "component '#{name}' must be an HTML file inside components/", near)
      end
      file = File.join(File.dirname(@deck), "components", "#{name}.html")
      html = AssetResolver.read(path)
      fragment = Nokogiri::HTML5.fragment(html)
      roots = fragment.children.reject { |node| node.comment? || (node.text? && node.text.strip.empty?) }
      template = roots.first
      unless roots.one? && template && template.name == "template" && template["data-component"] == name
        raise BuildError.new(kind: :layout, file:, line: template&.line || 1, message: "expected a template for component '#{name}'",
                             help: "wrap the component in <template data-component=\"#{name}\">")
      end
      template.css("*").each do |node|
        attributes = node.attribute_nodes.map(&:name)
        allowed = node.name == "slot" ? %w[name accepts arity] : ATTRIBUTES
        next if ELEMENTS.include?(node.name) && attributes.all? { |attr| allowed.include?(attr) || attr.start_with?("aria-") }

        raise BuildError.new(kind: :layout, file:, line: node.line, message: "unsupported element or attribute in component '#{name}'",
                             help: "use semantic HTML, class, id, ARIA attributes, and typed slots")
      end
      # The template's rendered wrapper carries an instance key even when the template has several roots.
      template.name = "div"
      template.attribute_nodes.each { |attr| template.remove_attribute(attr.name) unless attr.name == "data-component" }
      LayoutParser.template(name, html, file, template, aliases: @aliases)
    end
  end
end
