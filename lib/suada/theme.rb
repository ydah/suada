# frozen_string_literal: true

require "crass"
require "uri"

module Suada
  module Theme
    def self.build(paths, slides, layouts, keys, tones, fonts: {}, stylesheets: {})
      by_key = slides.group_by { |frame| frame.source.key }
      slots = (layouts + slides.flat_map(&:component_layouts)).flat_map { |layout| layout.slots.keys }.uniq
      paths.map { |path| Stylesheet.new(path, by_key, slots, keys, tones, fonts).build(stylesheets[path]) }.join("\n")
    end

    class Stylesheet
      Selector = Data.define(:refs, :alternatives, :scope)
      ATTRIBUTES = %w[slide-key empty-slots step k tone variant].freeze
      GROUP_RULES = %w[media supports layer container scope starting-style document].freeze

      @parsed = {} #: Hash[String, [String, Array[Crass::node]]]

      # Most edits change slides, not styles. Keep one parse per file.
      def self.parse(path, css)
        saved, nodes = @parsed[path]
        return nodes if nodes && saved == css

        Crass::Parser.new(css).parse_component_values.tap { |parsed| @parsed[path] = [css.dup, parsed] }
      end

      def initialize(path, by_key, slots, keys, tones, fonts)
        @path, @by_key, @slots, @keys, @tones, @fonts = path, by_key, slots, keys, tones, fonts
        @edits = []
        @line_ends = []
      end

      def build(original = nil)
        original ||= AssetResolver.read(@path)
        # Crass positions count characters after CSS newline preprocessing.
        css = original.gsub(/\r\n|[\r\f]/, "\n")
        offset = 0
        css.each_line { |line| @line_ends << (offset += line.size) }
        rules(self.class.parse(@path, css), nil)
        return original if @edits.empty?

        @edits.reverse_each { |start, finish, url| css[start...finish] = %(url("#{url}")) }
        css
      end

      private

      def rules(nodes, scope)
        prelude = [] #: Array[Crass::node]
        nodes.each do |node|
          if node[:node] == :semicolon
            prelude.clear
          elsif node[:node] == :simple_block && node[:start] == "{"
            first = prelude.find { |item| item[:node] != :whitespace }
            if first && first[:node] == :at_keyword
              name = first[:value].downcase
              rules(node[:value], scope) if GROUP_RULES.include?(name)
              font_face(node[:value]) if name == "font-face"
            elsif first && first[:node] == :ident && first[:value].start_with?("--") &&
                  prelude.reject { |item| item[:node] == :whitespace }[1]&.[](:node) == :colon
              next # A custom property's component values run to the semicolon.
            elsif first
              child_scope = selectors(prelude, scope)
              rules(node[:value], child_scope)
            end
            prelude.clear
          else
            prelude << node
          end
        end
      end

      def selectors(nodes, inherited)
        branches = parse_list(nodes)
        branches.each { |branch| check_selector(branch, inherited) }
        intersect(inherited, union(branches))
      end

      def parse_list(nodes)
        nodes.slice_before { |n| n[:node] == :comma }.map { |branch| parse_selector(branch) }
      end

      def union(branches)
        branches.any? { |branch| !branch.scope } ? nil : branches.flat_map { |branch| branch.scope || [] }.uniq
      end

      def intersect(left, right)
        return right unless left
        right ? left & right : left
      end

      def parse_selector(nodes)
        refs = [] #: Array[reference]
        alternatives = [] #: Array[Selector]
        scope = nil #: scope
        nodes.each_with_index do |node, index|
          if node[:node] == :simple_block && node[:start] == "["
            ref = attribute(node)
            if ref
              refs << ref
              scope = intersect(scope, [ref[1]]) if ref[0] == "slide-key"
            end
          elsif node[:node] == :ident && node[:value].start_with?("slot-") && index.positive? && nodes.fetch(index - 1)[:value] == "."
            refs << ["class", node[:value].delete_prefix("slot-"), node[:pos]]
          elsif node[:node] == :function && %w[is where not has].include?(node[:name].downcase)
            branches = parse_list(node[:value])
            alternatives.concat(branches)
            scope = intersect(scope, union(branches)) if %w[is where].include?(node[:name].downcase)
          end
        end
        Selector.new(refs, alternatives, scope)
      end

      def check_selector(branch, inherited)
        scope = intersect(inherited, branch.scope)
        validate(branch.refs, scope) unless branch.refs.empty?
        branch.alternatives.each { |child| check_selector(child, scope) }
      end

      def attribute(node)
        name, operator, value, *rest = node[:value].reject { |item| item[:node] == :whitespace }
        return unless name && name[:node] == :ident && operator && value && rest.empty?
        return unless operator[:node] == :include_match || operator[:value] == "="
        return unless %i[ident string number].include?(value[:node])

        kind = name[:value].downcase.delete_prefix("data-")
        return unless ATTRIBUTES.include?(kind) && name[:value].downcase.start_with?("data-")

        [kind, value.fetch(:repr, value[:value]).to_s, name[:pos]]
      end

      def validate(refs, scope)
        refs.each do |kind, value, pos|
          if kind == "slide-key" && !@by_key.key?(value)
            error(pos, "unknown slide key '#{value}' in override selector", "known keys: #{@by_key.keys.sort.join(', ')}", code: "SU0601")
          end
        end
        frames = scope ? scope.flat_map { |key| @by_key.fetch(key, []) } : @by_key.values.flatten
        slots = scope ? frames.flat_map { |frame| [frame.layout, *frame.component_layouts] }.flat_map { |layout| layout.slots.keys }.uniq : @slots
        refs.each do |kind, value, pos|
          case kind
          when "tone"
            error(pos, "unknown tone '#{value}'", "use a marker or callout tone present in this deck") unless @tones.include?(value)
          when "k"
            error(pos, "selector refers to an automatic key '#{value}'", "give the element an explicit key") if value.start_with?("~")
            unless frames.any? { |frame| @keys.fetch(frame.source.key).include?(value) }
              error(pos, "unknown element key '#{value}'", "use an explicit key present in the selected slides")
            end
          when "step"
            unless /\A[1-9]\d*\z/.match?(value) && frames.any? { |frame| frame.step.number == value.to_i }
              error(pos, "unknown step '#{value}' in override selector", "use a step number present in the selected slides")
            end
          when "variant"
            unless frames.any? { |frame| frame.source.settings[:variant] == value }
              error(pos, "unknown variant '#{value}'", "use a page variant present in the selected slides")
            end
          when "class", "empty-slots"
            error(pos, "unknown slot '#{value}' in override selector", "known slots: #{slots.sort.join(', ')}") unless slots.include?(value)
          end
        end
      end

      def font_face(nodes)
        nodes.chunk_while { |left, _right| left[:node] != :semicolon }.each do |declaration|
          tokens = declaration.reject { |item| item[:node] == :whitespace }
          next unless tokens[0]&.[](:node) == :ident && tokens[0]&.[](:value)&.downcase == "src" && tokens[1]&.[](:node) == :colon

          tokens.drop(2).each do |node|
            if node[:node] == :url
              rewrite_font(node[:value], node[:pos], node[:pos] + node[:raw].size)
            elsif node[:node] == :function && node[:name].casecmp?("url")
              value = node[:value].find { |item| item[:node] == :string }
              last = node[:tokens].last
              rewrite_font(value[:value], node[:tokens].first[:pos], last[:pos] + last[:raw].size) if value
            end
          end
        end
      end

      def rewrite_font(url, start, finish)
        return if url.match?(%r{\A(?:[a-z][a-z\d+.-]*:|//)}i)
        match = %r{\A(?:\.\.?/)?fonts/([^/?#]+)\z}.match(url)
        file = URI::RFC2396_PARSER.unescape(match[1] || raise) if match
        destination = @fonts[file] if file
        error(start, "missing packaged font '#{url}'", "place the font in fonts/ and reference ../fonts/filename") unless destination
        @edits << [start, finish, destination]
      end

      def error(pos, message, help, code: "SU0600")
        line = (@line_ends.bsearch_index { |finish| finish > pos } || @line_ends.size) + 1
        raise BuildError.new(kind: :theme, file: @path, line:, message:, help:, code:)
      end
    end
  end
end
