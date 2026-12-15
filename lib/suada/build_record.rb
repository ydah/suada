# frozen_string_literal: true

require "find"
require "tempfile"

module Suada
  class BuildRecord
    def initialize(deck, out)
      @deck = deck
      @root = File.realpath(out)
      parent = File.join(File.realpath(File.dirname(deck.path)), ".suada")
      @dir = File.join(parent, "builds")
      @file = File.join(@dir, "#{Digest::SHA256.hexdigest(@root)}.json")
      if [parent, @dir, @file].any? { |f| File.symlink?(f) } ||
         File.join(@dir, "").start_with?(File.join(@root, "")) || File.join(@root, "").start_with?(File.join(parent, ""))
        reject("choose a separate output directory and a local .suada/builds directory")
      end
    end

    def prepare(stage)
      FileUtils.mkdir_p(@dir, mode: 0o700)
      @record = { version: "suada.build/1", root: @root, edition: @deck.edition, input: @deck.input_digest,
                  display: @deck.display_digest, files: inventory(stage) }
    end

    def save
      Tempfile.create("build", @dir) do |file|
        file.write(JSON.generate(@record))
        file.close
        File.rename(file.path, @file)
      end
    end

    def verify
      reject("missing build record") unless File.file?(@file)
      data = JSON.parse(File.binread(@file))
      unless data.is_a?(Hash) && data["version"] == "suada.build/1" && data["root"] == @root &&
             data["edition"] == @deck.edition && data["input"] == @deck.input_digest &&
             data["display"] == @deck.display_digest && data["files"].is_a?(Hash)
        reject("edition or input differs from the build")
      end
      expected = data.fetch("files")
      actual = inventory(@root)
      changed = (actual.keys | expected.keys).reject { |name| actual[name] == expected[name] }
      reject("unexpected, missing or changed files: #{changed.join(', ')}") unless changed.empty?
    rescue JSON::ParserError
      reject("unreadable build record")
    end

    private

    def inventory(dir)
      entries = {} #: Hash[String, [Integer, String]]
      Find.find(dir, ignore_error: false) do |path|
        reject("unexpected link: #{path}") if File.symlink?(path)
        next if File.directory?(path)
        reject("unexpected file: #{path}") unless File.file?(path)
        entries[path.delete_prefix(File.join(dir, ""))] = [File.size(path), Digest::SHA256.file(path).hexdigest]
      end
      entries
    end

    def reject(message)
      raise BuildError.new(kind: :publish, code: "SU0903", file: @root, message:,
                           help: "rebuild the public edition in a clean directory before publishing")
    end
  end
end
