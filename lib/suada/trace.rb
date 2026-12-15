# frozen_string_literal: true

require "json"
require "fileutils"
require "tmpdir"
require "tempfile"
require "digest"
require_relative "pipeline"
require_relative "diagnostics"
require_relative "trace_recordings"

module Suada
  class Trace
    NAME = /\A[a-z][a-z0-9-]*\z/
    SIGNATURE = /\n\[suada-trace-([0-9a-f]{64})\]: #\n\z/

    def self.write(input, key:, out:, split: nil, range: nil, map: nil)
      new(input, key).write(out, split, range, map)
    end

    def initialize(input, key)
      @file = File.expand_path(input)
      @key = key
      @event = nil
      @ids = Set.new
      fail_at("invalid slide key") unless NAME.match?(key)
    end

    def write(out, split, range, map)
      frames = read_frames
      @event = nil
      fail_at("expected a nonempty frames array") unless frames.is_a?(Array) && !frames.empty?
      first, last = bounds(range, frames.length)
      fail_at("split must be between 1 and 200") unless (split || 200).between?(1, 200)
      fail_at("frame #{first + 200} exceeds 200 steps; use --split 200") if !split && last - first >= 200
      events = [] #: Array[{ event: Integer, id: String, target: String }]
      slides = frames.slice((first - 1)...last).to_a.each_slice(split || 200).map.with_index do |chunk, index|
        key = index.zero? ? @key : "#{@key}-#{index + 1}"
        chunk.map.with_index do |frame, step|
          number = first + (index * (split || 200)) + step
          @event = number
          markdown = render(frame, key, step)
          events << { event: number, id: frame.fetch("id"), target: "##{key}/#{step + 1}" } if map
          markdown
        end.join("\n\n")
      end
      @event = nil
      body = slides.join("\n\n---\n\n") + "\n"
      text = body + "\n[suada-trace-#{Digest::SHA256.hexdigest(body)}]: #\n"
      validate(text, first, split || 200)
      install(out, text)
      map&.puts(JSON.pretty_generate(version: "suada.trace-map/1", events:))
      text
    rescue JSON::ParserError, SystemCallError => error
      fail_at(error.message)
    end

    private

    def bounds(range, size)
      return [1, size] unless range
      match = /\A([1-9]\d*)(?:-([1-9]\d*))?\z/.match(range)
      first = match&.[](1).to_i
      last = (match&.[](2) || first).to_i
      fail_at("invalid frame range #{range} for #{size} frames") unless first.between?(1, last) && last <= size
      [first, last]
    end

    def validate(text, first, width)
      Dir.mktmpdir("suada-trace") do |dir|
        Pipeline::Session.new(File.join(dir, "trace.md")).compile(text:)
      end
    rescue BuildError => error
      @event = first + (((error.slide_number || 1) - 1) * width) + (error.step_number || 1) - 1
      fail_at(error.message)
    end

    def install(out, text)
      if File.exist?(out) || File.symlink?(out)
        fail_at("choose a regular output file") unless File.file?(out) && !File.symlink?(out)
        existing = File.binread(out)
        signature = SIGNATURE.match(existing)
        unless signature && Digest::SHA256.hexdigest(signature.pre_match) == signature[1]
          fail_at("output was edited or belongs to another author; use a different -o path")
        end
      end
      parent = File.dirname(out)
      FileUtils.mkdir_p(parent)
      Tempfile.create(".suada-trace-", parent) do |temp|
        temp.write(text)
        temp.close
        File.rename(temp.path, out)
      end
    end

    def render(frame, key, step)
      fail_at("expected a frame object") unless frame.is_a?(Hash)
      name = frame["id"]
      fail_at("invalid or duplicate id #{name.inspect}") unless name.is_a?(String) && NAME.match?(name) && @ids.add?(name)
      header = if step.zero?
                 "<!-- #{JSON.generate(key:, first_step: name)} -->\n# #{@title}"
               else
                 "+++ {carry name=#{name}}"
               end
      return "#{header}\n\n#{frame.fetch(:body)}" if frame.key?(:body)
      nodes = frame.key?("nodes") ? labels(frame["nodes"]) : {} #: Hash[String, String]
      focus = frame.fetch("focus", [])
      fail_at("focus must be an array of visible IDs") unless focus.is_a?(Array)
      shown = Set.new #: Set[String]
      paragraphs = [header]
      { "stack" => "スタック", "input" => "残り入力" }.each do |field, caption|
        ids = frame[field]
        fail_at("#{field} must be an array") unless ids.is_a?(Array)
        tokens = ids.map do |id|
          fail_at("unknown #{field} token #{id.inspect}") unless @tokens.key?(id)
          fail_at("repeated token #{id}") unless shown.add?(id)
          keyed(id, @tokens.fetch(id), focus)
        end
        paragraphs << "#{caption}　#{tokens.empty? ? '∅' : tokens.join(' ')}"
      end
      paragraphs << "操作　#{literal(frame['action'])}"
      nodes.each_key { |id| fail_at("repeated node #{id}") unless shown.add?(id) }
      fail_at("invalid focus target") unless focus.all? { |id| shown.include?(id) }
      paragraphs.concat(tree(nodes, frame.fetch("edges", []), focus))
      paragraphs.join("\n\n")
    end

    def tree(nodes, edges, focus)
      fail_at("edges must be an array") unless edges.is_a?(Array)
      children = {} #: Hash[String, Array[String]]
      assigned = Set.new #: Set[String]
      edges.each do |edge|
        fail_at("unknown edge endpoint") unless edge.is_a?(Array) && edge.size == 2 && edge.all? { |id| nodes.key?(id) }
        from, to = edge
        fail_at("multiple parents for #{to}") unless assigned.add?(to)
        (children[from] ||= []) << to
      end
      queue = nodes.keys - assigned.to_a
      rows = queue.map { |id| keyed(id, nodes.fetch(id), focus) }
      queue.each do |id|
        branches = children.fetch(id, [])
        next if branches.empty?
        rows << "#{nodes.fetch(id)} → #{branches.map { |child| keyed(child, nodes.fetch(child), focus) }.join(' ')}"
        queue.concat(branches)
      end
      fail_at("cycle in tree") if queue.length != nodes.length
      rows
    end

    def keyed(id, text, focus)
      "[#{text}]{k=#{id}#{' mark=a' if focus.include?(id)}}"
    end

    def labels(values)
      fail_at("expected labels keyed by ID") unless values.is_a?(Hash) && values.keys.all? { |id| NAME.match?(id) }
      values.transform_values { |value| literal(value) }
    end

    def literal(value)
      unless value.is_a?(String) && !value.strip.empty? && !value.match?(/[[:cntrl:]]|#{Parser::InlineSpans::RESERVED}/)
        fail_at("expected nonempty single-line text")
      end
      return value if value.match?(/\A[\p{L}\p{N} +()→=\-]+\z/) && value == value.strip

      fence = "`" * (1 + (value.scan(/`+/).map(&:length).max || 0))
      "#{fence} #{value} #{fence}"
    end

    def fail_at(message)
      prefix = @event ? "frame #{@event}: " : ""
      raise BuildError.new(kind: :parse, code: "SU0230", file: @file, slide_key: @key,
                           message: "#{prefix}#{message}", help: "check the input IDs, fields and output path before regenerating")
    end
  end
end
