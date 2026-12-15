# frozen_string_literal: true

module Suada
  class Trace
    private

    def read_frames
      text = Source.read(@file).text

      data = JSON.parse(text, allow_duplicate_key: false)
      unless data.is_a?(Hash) && %w[suada.trace/1 suada.terminal/1].include?(data["version"])
        fail_at("expected suada.trace/1 or suada.terminal/1")
      end
      @title = literal(data["title"])
      return terminal(data["commands"]) if data["version"] == "suada.terminal/1"

      @tokens = labels(data["tokens"])
      data["frames"]
    end

    def fenced(text, focus = nil)
      fence = "~" * [3, (text.scan(/~+/).map(&:length).max || 0) + 1].max
      "#{fence}text#{focus ? " {focus=#{focus}}" : ""}\n#{text.chomp}\n#{fence}"
    end

    def terminal(commands)
      fail_at("expected commands") unless commands.is_a?(Array)
      commands.flat_map.with_index do |command, index|
        @event = index + 1
        unless command.is_a?(Hash) && command["command"].is_a?(String) && !command["command"].strip.empty? &&
               command["output"].is_a?(String) && command["exit"].is_a?(Integer) && command["id"].is_a?(String) &&
               NAME.match?(command["id"])
          fail_at("expected command id, command, output and integer exit status")
        end
        prompt = "$ #{command['command']}"
        output = "#{prompt}\n#{command['output']}"
        [prompt, output, "#{output.chomp}\nexit #{command['exit']}"].map.with_index do |value, step|
          clean = value.gsub(/\e\][^\a\e]*(?:\a|\e\\)|\e\[[0-?]*[ -\/]*[@-~]/, "")
                       .gsub(/\r\n?/, "\n").gsub(/[^\P{Cc}\n\t]/, "")
          { "id" => "#{command['id']}-#{%w[command output exit].fetch(step)}", body: fenced(clean) }
        end
      end
    end
  end
end
