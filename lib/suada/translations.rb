# frozen_string_literal: true

require "digest"
require "json"
require "tempfile"

module Suada
  module Translations
    VERSION = "suada.translations/1"

    def self.compare(source, target, update: false)
      raise UsageError, "choose a separate translation deck" if File.identical?(source.path, target.path)

      lock = "#{target.path}.suada-translation.lock"
      original = index(source)
      translation = index(target)
      pairs = (original.keys & translation.keys).to_h { |key| [key, [original.fetch(key), translation.fetch(key)]] }
      reviewed = load_review(lock)
      if update
        reviewed = pairs
        Tempfile.create(".suada-translation-", File.dirname(lock)) do |temp|
          temp.puts JSON.pretty_generate(version: VERSION, entries: reviewed)
          temp.close
          File.rename(temp.path, lock)
        end
      end
      missing = original.keys - translation.keys
      extra = translation.keys - original.keys
      stale = pairs.keys.reject { |key| reviewed[key] == pairs[key] }
      puts JSON.pretty_generate(missing:, extra:, stale:, reviewed: pairs.keys - stale,
                                identical: pairs.keys.select { |key| original[key] == translation[key] })
      missing.empty? && extra.empty? && stale.empty?
    rescue JSON::ParserError, SystemCallError => error
      raise BuildError.new(kind: :source, file: lock, message: error.message, help: "check the translation record and its permissions")
    end

    def self.load_review(file)
      raise UsageError, "translation lock cannot be a symlink" if File.symlink?(file)
      return {} unless File.exist?(file)

      data = JSON.parse(File.read(file))
      unless data.is_a?(Hash) && data["version"] == VERSION && data["entries"].is_a?(Hash)
        raise UsageError, "unexpected translation lock: #{file}"
      end
      data.fetch("entries")
    end

    def self.index(deck)
      result = {} #: Hash[String, String]
      deck.slides.each do |slide|
        raise UsageError, "give '#{slide.key}' an explicit slide key" unless slide.settings[:key]
        names = deck.step_names[slide.key]&.invert
        slide.steps.each do |step|
          name = names&.[](step.number)
          if !name && slide.steps.length > 1
            raise UsageError, "give #{slide.key}/#{step.number} a step name before comparing translations"
          end
          title, body = Emitter::Static.content(step)
          doc = Nokogiri::HTML5.fragment(body)
          text = [title, doc.text, doc.css("a[href]").map { |node| node["href"] }]
          result["#{slide.key}/#{name ? "@#{name}" : "1"}"] = Digest::SHA256.hexdigest(JSON.generate(text))
        end
      end
      result
    end
    private_class_method :index, :load_review
  end
end
