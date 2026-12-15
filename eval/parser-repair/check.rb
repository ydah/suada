# frozen_string_literal: true

require_relative "../../lib/suada/lint"

module ParserRepair
  PROMPTS = JSON.parse(File.read(File.join(__dir__, "prompts.json"))).freeze
  NOTES = File.read(File.join(__dir__, "dangling-else/before.md")).scan(/<!-- ([A-Z].*?) -->/).flatten.freeze

  def self.check(id, path)
    deck = Suada.compile(path)
    checks = { content_pass: preserved?(deck, id), public_pass: public?(deck) }
    if ENV["SUADA_EVAL_VISUAL"] == "1"
      measurements = []
      findings = Suada::Lint.run(deck, path, measurements:)
      checks[:visual_rules] = measurements.filter_map { |item| item["rule"] if item["status"] == "fail" }.uniq
      checks[:visual_pass] = findings.none? { |finding| finding.severity == "error" } && !checks[:visual_rules].include?("content-loss")
    end
    checks
  end

  def self.preserved?(deck, id)
    slide = deck.slides.first
    return false unless deck.slides.one? && slide.key == (id == "lexing" ? "tokens" : id) && slide.steps.length == 2

    steps = slide.steps.map { |step| Nokogiri::HTML5.fragment(step.html) }
    case id
    when "lexing"
      text = steps.last.css(".slot-body").text
      steps.all? { |step| step.css("pre code").text.strip == "echo 12 + 7;" } &&
        %w[T_ECHO T_LNUMBER 12 7 + ;].all? { |token| text.include?(token) }
    when "precedence"
      keys = steps.map do |step|
        %w[+ *].map do |operator|
          step.css("[data-k]").find { |node| node.text == operator }&.[]("data-k")
        end
      end
      keys.first == keys.last && keys.first.compact.uniq.size == 2 &&
        steps.all? { |step| step.css(".slot-body").text.delete(" ()\n") == "2+3*4" } &&
        steps.last.css("pre code").text.delete(" \n") == "Add(2,Multiply(3,4))"
    when "shift-reduce"
      actions = steps.last.css("tbody td:last-child").map { |cell| cell.text.split.first.to_s.downcase }
      steps.all? { |step| step.css(".slot-title").text == "Shift and reduce" && step.css("pre code").text.strip == "expr -> NUMBER '+' NUMBER" } &&
        actions == %w[shift shift shift reduce]
    when "dangling-else"
      code = steps.map { |step| step.css("pre .language-php").text }
      deck.settings[:notes] == "step" && slide.speaker_notes.map(&:text) == NOTES && slide.speaker_notes.map(&:step) == [1, 2] &&
        !code.first.include?("{") && code.last.include?("{") && code.first.delete(" \n") == code.last.delete(" {}\n") &&
        steps.all? { |step| step.css(".suada-code-line:not([data-dim])").map(&:text).one? { |line| line.include?("else") } }
    end
  end

  def self.public?(deck)
    Dir.mktmpdir("suada-public-") do |dir|
      Suada::Emitter::Distribution.write(deck, out: dir, cover: false)
      Suada::Emitter::Static.single_file(deck, File.join(dir, "single.html"))
      markers = NOTES + deck.slides.flat_map(&:speaker_notes).map(&:text).reject(&:empty?)
      Dir.glob(File.join(dir, "**", "*.{html,json}")).none? do |file|
        text = File.read(file)
        File.basename(file) == "notes.json" || markers.any? { |secret| text.include?(secret) }
      end
    end
  end
end
