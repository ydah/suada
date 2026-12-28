# frozen_string_literal: true

module Suada
  # Finds the highlighter for the name of a language after the opening of a code block.
  module Language
    # The names that other tools know and Rouge does not, or whose file extension belongs to another language in Rouge.
    ALIASES = {
      "asm" => "nasm", "shellscript" => "shell", "fish" => "shell", "shellsession" => "console", "jsonl" => "json", "ndjson" => "json",
      "env" => "properties", "dotenv" => "properties", "postgres" => "sql", "postgresql" => "sql", "pgsql" => "sql", "mysql" => "sql", "sqlite" => "sql",
      "python3" => "python", "py3" => "python", "ipython" => "python", "starlark" => "python", "systemverilog" => "verilog", "jinja2" => "jinja",
      "less" => "scss", "postcss" => "scss", "vba" => "vb", "vbnet" => "vb", "typ" => "plaintext", "typst" => "plaintext",
      "plain" => "plaintext", "log" => "plaintext", "ansi" => "plaintext"
    }.freeze

    def self.find(name) = Rouge::Lexer.find(ALIASES.fetch(name, name)) || Rouge::Lexer.guesses(filename: "x.#{name}").first

    def self.names = Rouge::Lexer.all.flat_map { |lexer| [lexer.tag, *lexer.aliases] } + ALIASES.keys
  end
end
