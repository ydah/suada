# frozen_string_literal: true

require "find"

module Suada
  module Publisher
    PRIVATE_FILES = %w[notes.json present.html presenter.html shell.js presenter.js preview.js].freeze
    MIN_NOTE_LENGTH = 12

    def self.run(deck, dir, command)
      raise UsageError, "publish requires -- COMMAND [ARG...]" if command.empty?

      if deck.project.configured
        raise UsageError, "publish requires --edition with purpose public" unless deck.purpose == "public"
        BuildRecord.new(deck, dir).verify
      end
      manifest = File.join(dir, "manifest.json")
      reject_file(manifest) unless File.file?(manifest) && !File.symlink?(manifest)
      data = JSON.parse(File.binread(manifest))
      reject_file(manifest) unless data.is_a?(Hash) && data["generator"] == "suada"
      notes = deck.slides.flat_map(&:speaker_notes).flat_map { |note| note_candidates(note) }
                  .select { |text, _line| text.length >= MIN_NOTE_LENGTH }.uniq(&:first)
      Find.find(dir) do |path|
        reject_file(path) if File.symlink?(path) || PRIVATE_FILES.include?(File.basename(path))
        next if File.directory?(path)

        reject_file(path) unless File.file?(path)
        if notes.empty?
          reject_file(path) if marked_private?(path)
          next
        end

        contents = File.binread(path)
        reject_file(path) if contents.include?(Manifest::PRIVATE_NOTES_MARKER)
        text = normalize_whitespace(contents.force_encoding(Encoding::UTF_8).scrub)
        match = notes.find { |note, _line| text.include?(note) }
        if match
          raise BuildError.new(kind: :asset, code: "SU0901", message: "file contains a speaker note from #{deck.path}:#{match.last}", file: path,
                               help: "remove the copied note from the distribution before publishing")
        end
      end
      executable = command.fetch(0)
      pid = Process.spawn([executable, executable], *command.drop(1))
      status = Process.wait2(pid).last
      status.exitstatus || (128 + (status.termsig || raise))
    rescue JSON::ParserError, SystemCallError => e
      raise BuildError.new(kind: :asset, code: "SU0902", message: e.message, file: dir, help: "check the distribution and deployment command")
    end

    def self.marked_private?(path)
      marker = Manifest::PRIVATE_NOTES_MARKER
      overlap = "".b
      File.open(path, "rb") do |file|
        while (chunk = file.read(65_536))
          return true if (overlap + chunk).include?(marker)

          overlap = chunk.byteslice(-marker.bytesize, marker.bytesize) || chunk
        end
      end
      false
    end

    def self.reject_file(path)
      raise BuildError.new(kind: :asset, code: "SU0902", message: "cannot publish this file", file: path,
                           help: "build a clean Suada distribution before publishing")
    end

    def self.note_candidates(note)
      line = note.line
      paragraphs = note.body.split(/(\n[[:space:]]*\n)/).each_slice(2).map do |parts|
        paragraph = parts.fetch(0)
        separator = parts[1]
        start = line + paragraph[/\A[[:space:]]*/].to_s.count("\n")
        line += paragraph.count("\n") + separator.to_s.count("\n")
        [normalize_whitespace(paragraph), start] #: [String, Integer]
      end
      whole = [normalize_whitespace(note.body), note.line] #: [String, Integer]
      [whole, *paragraphs]
    end

    def self.normalize_whitespace(text) = text.gsub(/[[:space:]]+/, " ").strip
    private_class_method :marked_private?, :reject_file, :note_candidates, :normalize_whitespace
  end
end
