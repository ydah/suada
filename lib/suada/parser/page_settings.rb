# frozen_string_literal: true

require "json"
require_relative "../attributes"
require_relative "../colors"
require_relative "../planned_time"

module Suada
  class Parser
    module PageSettings
      KEYS = %w[key first_step layout section time skip draft transition variant background dim footer reveal widths font_size].freeze
      COLOR = Colors::HEX
      HELP = "write one JSON object in a standalone HTML comment"
      SWITCH = "write true or false without quotes"
      VALUES = {
        "first_step" => "use lowercase letters, digits and hyphens, starting with a letter", "key" => "use lowercase letters, digits and hyphens, such as my-slide",
        "variant" => "use lowercase letters, digits and hyphens", "section" => "write some text in quotes", "layout" => "write the name of a layout in quotes, such as \"center\"",
        "background" => "write the path of an image or a color such as #1e2761 or navy in quotes", "dim" => SWITCH, "skip" => SWITCH, "draft" => SWITCH, "footer" => SWITCH, "reveal" => SWITCH,
        "font_size" => "write a number of pixels from 12 to 200 without quotes, such as 26",
        "widths" => "write the share of each column, such as \"2:1\"",
        "time" => "write minutes such as 5, or a duration in quotes such as \"1m30s\""
      }.freeze

      # What other tools call these settings, and settings that belong elsewhere.
      OTHER_TOOLS = {
        **{ "skip" => %w[hide hidden], "background" => %w[bg image backgroundImage backgroundColor], "key" => %w[id name slug routeAlias], "font_size" => %w[size] }.flat_map do |setting, names|
          names.map { |name| [name, "did you mean '#{setting}'?"] }
        end.to_h,
        "title" => "write the title as a heading, such as # Title", "class" => 'set a layout, such as "layout":"center"',
        "notes" => "write speaker notes in a comment of their own, such as <!-- Mention the date. -->"
      }.freeze

      def self.parse(comment, file, line, transitions = Attributes::TRANSITIONS)
        fields = JSON.parse(comment)
        fields = fields.merge("background" => Colors.hex(fields["background"]) || fields["background"]) if fields["background"].is_a?(String)
        invalid = fields.keys - KEYS
        error(file, line, "unknown page setting '#{invalid.first}'", OTHER_TOOLS.fetch(invalid.fetch(0)) { |name| Hint.near(name, KEYS, "use one of: #{KEYS.join(', ')}") }) unless invalid.empty?
        fields.each do |name, value|
          valid = case name
                  when "first_step" then value.is_a?(String) && /\A[a-z][a-z0-9-]*\z/.match?(value)
                  when "key", "variant" then value.is_a?(String) && Attributes::KEY.match?(value)
                  when "transition" then transitions.include?(value)
                  when "section", "layout" then value.is_a?(String) && !value.strip.empty?
                  when "background" then value.is_a?(String) && !value.strip.empty? && (COLOR.match?(value) || !value.match?(/\A(?:#|\w+(?:\(.*\))?\z)/))
                  when "dim", "skip", "draft", "footer", "reveal" then [true, false].include?(value)
                  when "font_size" then value.is_a?(Integer) && value.between?(12, 200)
                  when "widths" then value.is_a?(String) && /\A[1-9]\d?(?::[1-9]\d?){1,2}\z/.match?(value)
                  when "time" then !PlannedTime.parse(value).nil?
                  else raise ArgumentError, "unhandled setting #{name}"
                  end
          help = name == "transition" ? Hint.transition(value, transitions) : VALUES.fetch(name)
          help = Hint.near(value, Colors::NAMES.keys, help) if name == "background" && !valid
          error(file, line, "invalid value for '#{name}': #{value.is_a?(String) ? value : JSON.generate(value)}", help) unless valid
        end
        if fields.key?("time") && !fields.key?("section")
          error(file, line, "time belongs to a section", 'add the name of the section, such as "section":"Introduction"')
        end
        if fields["dim"] && COLOR.match?(fields["background"].to_s)
          error(file, line, "dim darkens an image and not a color", "remove dim, or choose a darker color")
        end
        if fields["dim"] && !fields.key?("background")
          error(file, line, "dim needs a background image", 'add the path of the image, such as "background":"images/photo.jpg"')
        end
        if fields.key?("widths") && fields["layout"] != "columns"
          error(file, line, "widths needs the columns layout", 'add "layout":"columns"')
        end
        if fields["draft"] && (fields["skip"] || fields.key?("section"))
          error(file, line, "a draft slide cannot be skipped or start a section")
        end
        fields["time"] = PlannedTime.parse(fields["time"]) if fields.key?("time")
        fields.transform_keys(&:to_sym)
      rescue JSON::ParserError
        fixed = repair(comment)
        error(file, line, "invalid JSON in page settings", fixed ? "write <!-- #{fixed} -->" : HELP)
      end

      # Adds the quotes that JSON needs, as in {key: intro}, and replaces curly and single ones.
      def self.repair(comment)
        text = comment.tr("“”‘’'", '"').gsub(/(?<=:)\s*(?:true|false)\b/i, &:downcase).gsub(/([{,]\s*)(\w+)(?=\s*:)/, '\1"\2"').gsub(/(:\s*)(?!(?:true|false)\b)([[:alpha:]][^",{}]*?)(?=\s*[,}])/, '\1"\2"')
        fields = JSON.parse(text.sub(/,\s*\}/, "}"))
        JSON.generate(fields) if (fields.keys - KEYS).empty?
      rescue JSON::ParserError
        nil
      end

      def self.error(file, line, message, help = HELP)
        raise BuildError.new(kind: :parse, file:, line:, message:, help:)
      end
      private_class_method :error, :repair
    end
  end
end
