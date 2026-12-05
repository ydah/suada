# frozen_string_literal: true

require "strscan"

module Suada
  module Theme
    TOKEN = %r{/\*|[^/"'{};,]+|.}m
    REFERENCE = /\[\s*data-(slide-key|empty-slots|step|k|tone)\s*(?:=|~=)\s*(?:"([^"]*)"|'([^']*)'|([^\s\]]+))\s*\]|\.(slot-[a-z0-9-]+)|\[(?:[^\]"']|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')*\]/
    module_function

    def build(paths, slides, layouts, keys, tones)
      by_key = slides.group_by { |frame| frame.source.key }
      all_slots = layouts.flat_map { |layout| layout.slots.keys }.uniq
      paths.map do |path|
        css = AssetResolver.read(path)
        each_selector(css) { |selector, line| validate(selector, line, path, by_key, all_slots, keys, tones) }
        css
      end.join("\n")
    end

    def each_selector(css)
      selectors = [] #: Array[[String, Integer]]
      buffer = +""
      line = start = 1
      scanner = StringScanner.new(css)
      while (token = scanner.scan(TOKEN))
        if token == "/*"
          until_close = scanner.scan_until(%r{\*/})
          token << (until_close || scanner.rest)
          scanner.terminate unless until_close
        elsif token == '"' || token == "'"
          quote = token.dup
          while (char = scanner.getch)
            token << char
            break if char == quote

            token << scanner.getch.to_s if char == "\\"
          end
        end
        finish = line + token.count("\n")
        case token
        when "{"
          selectors << [buffer, start]
          selectors.each { |selector, first| yield selector, first unless selector.lstrip.start_with?("@") }
          selectors, buffer, start = [], +"", finish
        when ";", "}"
          selectors, buffer, start = [], +"", finish
        when ","
          selectors << [buffer, start]
          buffer, start = +"", finish
        else
          buffer << (token.start_with?("/*") ? token.gsub(/[^\n]/, " ") : token)
        end
        line = finish
      end
    end

    def validate(selector, first, path, by_key, all_slots, keys, tones)
      refs = [] #: Array[[String, String, Integer]]
      selector.scan(REFERENCE) do
        match = Regexp.last_match || raise
        kind = match[1]
        klass = match[5]
        next unless kind || klass

        value = klass ? klass.delete_prefix("slot-") : (match[2] || match[3] || match[4])
        line = first + selector[0...match.begin(0)].to_s.count("\n")
        refs << [kind || "class", value || raise, line]
      end
      scopes = refs.filter_map do |kind, value, line|
        next unless kind == "slide-key"
        next by_key[value] if by_key.key?(value)

        raise BuildError.new(kind: :theme, code: "SU0601", file: path, line:, message: "unknown slide key '#{value}' in override selector",
                             help: "known keys: #{by_key.keys.sort.join(', ')}")
      end
      frames = scopes.empty? ? by_key.values.flatten : scopes.flatten
      slots = scopes.empty? ? all_slots : frames.flat_map { |frame| frame.layout.slots.keys }.uniq
      refs.each do |kind, value, line|
        if kind == "tone"
          next if tones.include?(value)
          raise BuildError.new(kind: :theme, file: path, line:, message: "unknown tone '#{value}'",
                               help: "use a marker or callout tone present in this deck")
        end
        if kind == "k"
          raise BuildError.new(kind: :theme, file: path, line:, message: "selector refers to an automatic key '#{value}'",
                               help: "give the element an explicit key") if value.start_with?("~")
          next if frames.any? { |frame| keys.fetch(frame.source.key).include?(value) }

          raise BuildError.new(kind: :theme, file: path, line:, message: "unknown element key '#{value}'",
                               help: "use an explicit key present in the selected slides")
        end
        if kind == "step"
          next if /\A[1-9]\d*\z/.match?(value) && frames.any? { |frame| frame.step.number == value.to_i }

          raise BuildError.new(kind: :theme, file: path, line:, message: "unknown step '#{value}' in override selector",
                               help: "use a step number present in the selected slides")
        end
        next if kind == "slide-key" || slots.include?(value)

        raise BuildError.new(kind: :theme, file: path, line:, message: "unknown slot '#{value}' in override selector",
                             help: "known slots: #{slots.sort.join(', ')}")
      end
    end
  end
end
