# frozen_string_literal: true

require "digest"
require "json"
require "tempfile"
require "securerandom"

module Suada
  class RunStore
    FILES = %w[meta.json events.jsonl checkpoint.json previous.json].freeze
    attr_reader :id, :warning, :saved_at

    def initialize(deck, resume)
      @id = resume || SecureRandom.hex(16)
      @parent = File.join(File.dirname(deck.path), ".suada")
      @root = File.join(@parent, "runs")
      @dir = directory(@id)
      @meta = {"version" => "suada.run/1", "sessionId" => @id, "edition" => deck.edition, "inputDigest" => deck.input_digest,
               "renderingDigest" => deck.rendering_digest, "displayDigest" => deck.display_digest, "planDigest" => deck.plan_digest}
    end

    def start(deck, route, limit, record)
      [@parent, @root, @dir].each { |path| Dir.mkdir(path, 0o700) unless File.directory?(path) }
      @meta.merge!("route" => route, "limitMs" => limit, "record" => record, "complete" => false,
                   "steps" => deck.slides.to_h { |s| [s.key, s.steps.map { |step| Digest::SHA256.hexdigest(step.html) }] })
      atomic_write("meta.json", @meta)
    rescue SystemCallError => e
      raise UsageError, "Cannot create run #{@id}: #{e.message}"
    end

    def restore
      %w[checkpoint.json previous.json].each do |name|
        state = read(@dir, name)
        next unless state && state["version"] == "suada.checkpoint/1" && state["sessionId"] == @id
        unless %w[edition displayDigest planDigest].all? { |field| state[field] == @meta[field] }
          raise UsageError, "stage or plan changed; check #{@id} and start a new presentation under blackout"
        end
        next unless state["seq"].is_a?(Integer) && state["revision"].is_a?(Integer) && state["elapsedMs"].is_a?(Integer)
        next unless state["sections"].is_a?(Hash) && state["slides"].is_a?(Hash)
        @meta.merge!(state.slice("route", "limitMs", "record"))
        @meta["steps"] = read(@dir, "meta.json")&.dig("steps")
        state["inputChanged"] = state["inputDigest"] != @meta["inputDigest"]
        return state
      end
      raise UsageError, "No valid checkpoint for #{@id}; use a backup or start a new presentation"
    end

    def reconcile(seq)
      path = File.join(@dir, "events.jsonl")
      raise UsageError, "Missing run log for #{@id}" unless File.file?(path) && !File.symlink?(path)

      File.open(path, "r+b") do |file|
        1.upto(seq) do |n|
          line = file.gets
          raise UsageError, "Run log is incomplete at event #{n}" unless line && JSON.parse(line)["seq"] == n
        end
        # Only the checkpointed prefix was acknowledged. Keep any later bytes for diagnosis.
        offset = file.pos
        next if offset == file.size

        File.binwrite(File.join(@dir, "uncommitted-#{SecureRandom.hex(8)}"), file.read)
        file.truncate(offset)
        file.fsync
      end
    rescue SystemCallError, JSON::ParserError
      raise UsageError, "Cannot resume a damaged event log for #{@id}"
    end

    def save(state, event, checkpoint:, complete: false)
      return if @log_failed

      if event && @meta["record"]
        File.open(File.join(@dir, "events.jsonl"), File::WRONLY | File::APPEND | File::CREAT | File::NOFOLLOW, 0o600) do |file|
          file.puts(JSON.generate(event))
          file.fsync
        end
      end
      if checkpoint
        old = read(@dir, "checkpoint.json")
        atomic_write("previous.json", old) if old
        atomic_write("checkpoint.json", @meta.except("steps").merge(state).merge("version" => "suada.checkpoint/1"))
      end
      if event && event["kind"] == "stop"
        atomic_write("meta.json", @meta.merge(state.slice("elapsedMs", "slides", "sections", "longestDetourMs"),
                                               "complete" => complete, "ended" => true))
      end
      @saved_at = state.fetch("elapsedMs")
    rescue SystemCallError, IOError
      @log_failed = true
      @warning = "Could not update the run. Check disk space and use the last saved checkpoint."
    end

    def history
      return [] unless File.directory?(@root)

      Dir.children(@root).filter_map do |id|
        next unless /\A[0-9a-f]{32}\z/.match?(id) && id != @id

        dir = directory(id)
        data = read(dir, "meta.json")
        next unless data && data["version"] == "suada.run/1" && data["planDigest"] == @meta["planDigest"]

        data.slice("route", "complete", "elapsedMs", "slides", "sections", "longestDetourMs", "ended")
            .merge("id" => id, "modified" => File.mtime(dir).to_f)
      rescue UsageError, SystemCallError
        next
      end.sort_by { |run| -run.fetch("modified") }
    end

    def statistics(route)
      totals = Hash.new { |h, key| h[key] = [] } #: Hash[String, Array[Integer]]
      history.select { |r| r["complete"] && r["route"] == route }.first(5).each do |run|
        run["slides"].to_h.each { |key, time| totals[key] << time }
      end
      totals.transform_values do |times|
        times.sort!
        n = times.size
        {"medianMs" => (times.fetch((n - 1) / 2) + times.fetch(n / 2)) / 2, "minMs" => times.first, "maxMs" => times.last, "count" => n}
      end
    end

    def delete(id)
      raise ArgumentError unless history.any? { |run| run["id"] == id && run["ended"] }

      dir = directory(id)
      FILES.each do |name|
        path = File.join(dir, name)
        File.unlink(path) if File.file?(path)
      end
      Dir.rmdir(dir) if Dir.empty?(dir)
    end

    private

    def directory(id)
      raise UsageError, "Invalid run ID" unless id.is_a?(String) && /\A[0-9a-f]{32}\z/.match?(id)

      dir = File.join(@root, id)
      raise UsageError, "Run directory cannot be a symbolic link" if [@parent, @root, dir].any? { |path| File.symlink?(path) }

      dir
    end

    def read(dir, name)
      path = File.join(dir, name)
      return unless File.file?(path) && !File.symlink?(path)

      value = JSON.parse(File.read(path))
      value if value.is_a?(Hash)
    rescue JSON::ParserError, SystemCallError
      nil
    end

    def atomic_write(name, data)
      Tempfile.create("save-", @dir) do |file|
        file.write(JSON.generate(data))
        file.flush
        file.fsync
        File.rename(file.path, File.join(@dir, name))
      end
    end
  end
end
