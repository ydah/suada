# frozen_string_literal: true

require "json"
require "digest"
require "tempfile"
require "fileutils"
require_relative "motion/diff"

module Suada
  class Snippets
    VERSION = "suada.snippets/1"

    def self.check(deck, update: false, io: $stdout)
      new(deck, io).check(update)
    end

    def initialize(deck, io)
      @deck = deck
      @root = File.realpath(File.dirname(deck.path))
      @lock = File.join(@root, "suada-snippets.lock")
      @private = File.join(@root, ".suada")
      @cache = File.join(@private, "snippets.json")
      @io = io
    end

    def check(update)
      if [@private, @cache, @lock].any? { |file| File.symlink?(file) }
        fail_at("snippet records cannot be symbolic links")
      end
      pinned = load_entries(@lock)
      previous = load_entries(@cache)
      texts = {} #: Hash[String, String]
      entries = records(texts)
      changed = false
      (pinned.keys | entries.keys).each do |id|
        old = pinned[id]
        current = entries[id]
        next if old == current

        if old && current && old["digest"] == current["digest"] && old["file"] == current["file"]
          @io.puts "#{id}: source changed outside excerpt (#{current['file']})"
          next
        end
        changed = true
        value = current || old || raise
        @io.puts "#{id}: #{value['file']} lines #{value['lines'].join(', ')}"
        if old && current
          before = previous[old["digest"]]
          before ? diff(before, texts.fetch(value["digest"])) : @io.puts("Previous excerpt unavailable on this machine")
        else
          @io.puts(current ? "Added" : "Removed")
        end
      end
      return !changed unless update

      FileUtils.mkdir_p(@private, mode: 0o700)
      save(@cache, texts)
      save(@lock, entries)
      true
    rescue SystemCallError, JSON::ParserError => error
      fail_at(error.message)
    end

    private

    def records(texts)
      result = {} #: Hash[String, entry]
      files = {} #: Hash[String, Source]
      @deck.origins.each do |origin|
        source = origin["source"]
        next unless source

        pos = origin.fetch("position")
        key = pos.fetch("key")
        unless @deck.slides.any? { |slide| slide.settings[:key] == key }
          fail_at("give slide '#{key}' an explicit key before pinning")
        end
        step = @deck.step_names[key]&.key(pos["step"]) || pos["step"]
        id = [key, step, pos["slot"], origin["k"] || pos["ordinal"]].join("/")
        fail_at("ambiguous snippet #{id}; give each fence a distinct k") if result.key?(id)
        file = source.fetch("file")
        path = File.realpath(file, @root)
        fail_at("invalid snippet file #{file}") unless path.start_with?(File.join(@root, "")) && File.file?(path)
        document = files[file] ||= Source.read(path)
        lines = source.fetch("lines")
        text = lines.zip(origin.fetch("removedPrefixes")).map do |line, prefix|
          document.lines.fetch(line - 1).delete_prefix(prefix)
        end.join
        digest = Digest::SHA256.hexdigest(text)
        texts[digest] = text
        result[id] = { "file" => file, "digest" => digest, "fileDigest" => Digest::SHA256.hexdigest(document.text), "lines" => lines }
      end
      result
    rescue IndexError
      fail_at("source changed during check; retry")
    end

    def diff(before, after)
      left, right = before.lines, after.lines
      i = j = 0
      pairs = Motion::Diff.pairs(left, right)
      pairs << [left.size, right.size]
      pairs.each do |a, b|
        left[i...a].to_a.each { |line| @io.puts "- #{line}" }
        right[j...b].to_a.each { |line| @io.puts "+ #{line}" }
        i, j = a + 1, b + 1
      end
    end

    def load_entries(path)
      return {} unless File.exist?(path)
      data = JSON.parse(File.read(path))
      if data.is_a?(Hash) && data["version"] == VERSION && data["entries"].is_a?(Hash)
        entries = data["entries"]
        return entries if entries.values.all? do |v|
          path == @cache ? v.is_a?(String) : v.is_a?(Hash) && v["lines"].is_a?(Array) && v["digest"].is_a?(String)
        end
      end
      fail_at("invalid snippet record #{path}")
    end

    def save(path, entries)
      Tempfile.create(".snippets-", File.dirname(path)) do |temp|
        temp.puts JSON.pretty_generate(version: VERSION, entries:)
        temp.close
        File.rename(temp.path, path)
      end
    end

    def fail_at(message)
      raise BuildError.new(kind: :source, file: @lock, message:, help: "check the snippet records, then run snippets --update")
    end
  end
end
