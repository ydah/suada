# frozen_string_literal: true

module Suada
  class Trace
    private

    def read_frames
      text = Source.read(@file).text
      return benchmark(text) if File.extname(@file).downcase == ".csv"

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

    def benchmark(text)
      begin
        require "csv"
      rescue LoadError
        raise UsageError, "install the csv gem to read benchmark data"
      end
      rows = CSV.parse(text, headers: true)
      unless rows.headers == %w[category value unit trials code focus] && !rows.empty?
        fail_at("use the CSV header category,value,unit,trials,code,focus with at least one measurement")
      end
      @title = "Benchmark"
      unit = rows[0]["unit"]
      fail_at("expected a unit like ms") unless unit && /\A[\p{L}%\/]+\z/.match?(unit)
      values = rows.map.with_index do |row, i|
        @event = i + 1
        fail_at("use the same unit in every row") unless row["unit"] == unit
        fail_at("expected a positive trial count") unless /\A[1-9]\d*\z/.match?(row["trials"])
        next if row["value"].to_s.empty?
        n = Float(row["value"], exception: false)
        fail_at("expected a nonnegative value") unless n && n.finite? && n >= 0 && /\A\d+(?:\.\d+)?\z/.match?(row["value"])
        n
      end
      max = values.compact.max || 0.0
      axis = max.zero? ? 1.0 : max
      rows.map.with_index do |row, i|
        @event = i + 1
        fail_at("category cannot contain a pipe") if row["category"].to_s.include?("|")
        category = literal(row["category"])
        focus = row["focus"]
        fail_at("expected code and a line number") unless row["code"] && /\A[1-9]\d*\z/.match?(focus)
        n = values[i]
        bar = n ? "█" * (n / axis * 12).round : "—"
        table = "| Category | #{unit} | Trials | 0–#{axis.to_s.delete_suffix('.0')} #{unit} |\n" \
                "| --- | ---: | ---: | --- |\n| #{category} | #{n ? row['value'] : 'N/A'} | #{row['trials']} | #{bar} |"
        { "id" => "sample-#{i + 1}", body: "#{table}\n\n#{fenced(row['code'], focus)}" }
      end
    rescue CSV::MalformedCSVError => error
      fail_at(error.message)
    end
  end
end
