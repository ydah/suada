# frozen_string_literal: true

require "cgi/escape"
require "strscan"

module Suada
  # Turns CSV, or cells pasted from a spreadsheet, into the table that Markdown would write.
  module DataTable
    SEPARATORS = { "csv" => ",", "tsv" => "\t" }.freeze
    NUMBER = /\A[-+▲△]?[¥￥$€£]?-?\d[\d,.]*\s?[%％]?\z/
    module_function

    # Yields the index of the line at fault, or nil for the fence itself, a message and a hint.
    def html(text, language, columns = nil, &)
      (_, head), *body = rows(text, separator(text, language), &)
      yield 0, "#{language} needs a header and at least one row", "write the column names in the first line" unless head && body.any?
      body.each do |line, cells|
        next if cells.size == head.size

        yield line, "this row has #{cells.size} #{cells.one? ? 'cell' : 'cells'}, but the header has #{head.size}", "write one cell for each column, and put a cell that contains the separator in double quotes"
      end
      cells = body.map(&:last)
      if columns
        chosen = rows(columns, ",") { |_, message, help| yield nil, message, help }.flat_map(&:last).map do |name|
          head.index(name) || yield(nil, "unknown column '#{name}'", Hint.near(name, head, "choose from: #{head.join(', ')}"))
        end
        yield nil, "columns is empty", "choose from: #{head.join(', ')}" if chosen.empty?
        head, *cells = [head, *cells].map { |items| items.values_at(*chosen) }
      end
      right = head.each_index.map { |column| numbers?(cells.map { |row| row.fetch(column) }.reject(&:empty?), column) }
      "<table>\n<thead>\n#{row(head, 'th', right)}</thead>\n<tbody>\n#{cells.map { |items| row(items, 'td', right) }.join}</tbody>\n</table>\n"
    end

    # The first column often names dates, such as 1月 or 2026年, so a unit does not make it a column of numbers.
    def numbers?(texts, column)
      return false if texts.empty?

      texts = texts.map { |text| StandardComponents.halfwidth(text) }
      return true if texts.all?(NUMBER)

      units = texts.map { |text| text[StandardComponents::UNIT] }.uniq
      column.positive? && units.size == 1 && texts.all? { |text| NUMBER.match?(text.delete_suffix(units.first.to_s)) }
    end

    # Spreadsheets write semicolons in CSV where the comma is the decimal sign.
    def separator(text, language)
      head = text.lstrip[/\A(?:"[^"]*"|[^\n])*/].to_s.gsub(/"[^"]*"/, "")
      usual = SEPARATORS.fetch(language)
      return usual if language != "csv" || head.include?(usual)

      [";", "\t"].find { |mark| head.include?(mark) } || usual
    end

    def rows(text, separator)
      scanner = StringScanner.new(text)
      found = [] #: Array[[Integer, Array[String]]]
      line = 0
      until scanner.eos?
        first = line
        cells = [] #: Array[String]
        loop do
          quoted = scanner.scan(/ *"((?:[^"]|"")*)" */)
          cell = quoted ? scanner[1].to_s.gsub('""', '"') : scanner.scan(/[^#{separator}\n]*/).to_s
          yield line, "a cell has an unmatched double quote", 'close the quote, and write "" for a quote inside a quoted cell' if !quoted && cell.lstrip.start_with?('"')
          line += cell.count("\n")
          cells << cell.strip
          next if scanner.skip(/#{separator}/)
          break if scanner.eos? || scanner.skip(/\n/)

          yield line, "text follows a quoted cell", 'write "" for a quote inside a quoted cell'
        end
        line += 1
        found << [first, cells] unless cells.all?(&:empty?)
      end
      found
    end

    def row(cells, tag, right)
      items = cells.each_with_index.map { |cell, i| "<#{tag}#{' align="right"' if right[i]}>#{CGI.escapeHTML(cell).gsub("\n", '<br>')}</#{tag}>\n" }
      "<tr>\n#{items.join}</tr>\n"
    end
  end
end
