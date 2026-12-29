# frozen_string_literal: true

require "crass"

module Suada
  # Finds mistakes in CSS that make browsers skip a rule or a declaration without a word.
  class StylesheetCheck
    OPENING = { "{": :"}", "(": :")", "[": :"]", function: :")" }.freeze
    NOTE = "CSS reads // as code, so write notes as /* … */"
    private_constant :OPENING, :NOTE

    # Returns the line and the message of each mistake.
    def self.run(css) = new(css).run

    def initialize(css)
      @css = css.gsub(/\r\n|[\r\f]/, "\n")
      @found = [] #: Array[[Integer, String]]
      @statement = [] #: Array[Crass::node]
    end

    def run
      open = [] #: Array[Crass::node]
      Crass::Tokenizer.tokenize(@css).each do |token|
        kind = token[:node]
        next if %i[whitespace comment].include?(kind)
        # Everything after an open string means something else.
        return [mistake(token, "a quotation mark is not closed")] if kind == :bad_string

        inside = open.last
        if inside && inside[:node] != :"{"
          open.pop if OPENING[inside[:node]] == kind
          open << token if OPENING.key?(kind)
        elsif kind == :"{"
          selector unless variable?
          open << token
          @statement = []
        elsif kind == :"}"
          return @found << mistake(token, "'}' closes nothing") unless inside

          declaration
          open.pop
        elsif kind == :semicolon
          inside ? declaration : @statement = []
        else
          @statement << token
          open << token if OPENING.key?(kind)
        end
      end
      block = open.find { |token| token[:node] != :"{" } || open.first
      block ? [mistake(block, "'#{block[:raw]}' is not closed")] : @found
    end

    private

    def mistake(token, message) = [@css[0...token[:pos]].to_s.count("\n") + 1, message]

    def variable? = @statement.first&.[](:value).to_s.start_with?("--")

    def note?
      first, second = @statement
      first && second && first[:value] == "/" && second[:value] == "/" && second[:pos] == first[:pos] + 1
    end

    def selector
      @found << mistake(@statement.fetch(0), NOTE) if note?
    end

    def declaration
      name, colon, *value = @statement
      @statement = [] if name
      # An asterisk before a name is an old way to hide a declaration from browsers.
      return if !name || name[:node] == :at_keyword || name[:value] == "*"
      return @found << mistake(name, NOTE) if name[:value] == "/" && colon && colon[:value] == "/"
      return @found << mistake(name, "'#{name[:raw]}' needs a colon and a value") unless name[:node] == :ident && colon && colon[:node] == :colon
      return if name[:value].start_with?("--") || name[:value].downcase == "filter"

      value.zip(value.drop(1)) do |before, after|
        next unless after && after[:node] == :colon

        @found << mistake(before, "a semicolon is missing before '#{before[:raw]}'")
      end
    end
  end
end
