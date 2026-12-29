# frozen_string_literal: true

require "tempfile"
require "strscan"
require_relative "parser/code_attributes"
require_relative "migration/images"
require_relative "migration/marp"
require_relative "migration/slidev"
require_relative "migration/marp/html"
require_relative "migration/quarto"

module Suada
  module Migration
    def self.run(path, dry_run: false, notes: nil, from: nil, out: nil, download: false)
      source = Source.read(path)
      text = case from
             when "marp" then Marp.convert(source.text)
             when "slidev" then Slidev.convert(source)
             when "quarto" then Quarto.convert(source)
             # A chapter has images too, and it must not get the frontmatter of a deck.
             else download && !notes ? source.text : update(source, notes)
             end
      return text if dry_run

      if out
        raise UsageError, "#{out} already exists" if File.exist?(out)
        raise UsageError, "write the new deck to the folder of the original, where its images are" unless File.dirname(File.expand_path(out)) == source.dir
      end
      if download
        text, saved, failed = Images.download(text, source.dir)
        yield saved, failed if block_given?
      end
      if out
        File.write(out, text)
      elsif text != source.text
        replace(source, text)
      end
      text
    rescue SystemCallError => e
      raise BuildError.new(kind: :asset, message: Hint.system(e), file: out || path, help: "check that you can write to this folder")
    end

    # Names the parts of a deck from another tool that decide what it shows and that the new deck does not have.
    def self.left_out(text)
      prose = text.gsub(Slidev::Content::FENCE, "")
      head = prose[/\A---\n(.*?)^---$/m, 1].to_s
      theme = head[/^[ \t]*theme:[ \t]*\[?[ \t]*(?:default[ \t]*,[ \t]*)?["']?([^\s"'#,\]]+)/, 1]
      arrows = prose.scan(/<(?:v-?drag-?)?arrow\b/i).size
      cells = text.scan(Quarto::OUTPUT).size + prose.scan(Quarto::RESULT).size
      [("CSS" if prose.match?(/<style\b/i) || head.match?(/^[ \t]*(?:style|css):/)), ("scripts" if prose.match?(/<script\b/i)),
       ("the output of #{cells} code #{cells == 1 ? 'cell' : 'cells'}" if cells.positive?),
       ("#{arrows} #{arrows == 1 ? 'arrow' : 'arrows'}" if arrows.positive?),
       ("theme '#{theme}'" if theme && !%w[default gaia uncover light dark white black].include?(theme))].compact
    end

    def self.update(source, notes)
      settings = Frontmatter.parse(source)
      lines = source.lines.dup
      offset = settings.fetch(:body_start_line) - 1
      unless settings[:syntax_version] == 1 || offset == lines.size
        doc = Commonmarker.parse(lines.drop(offset).join)
        doc.each do |node|
          next unless node.type == :code_block && node.fenced?

          line = offset + node.source_position.fetch(:start_line)
          raw = lines.fetch(line - 1)
          next unless raw.include?("mark-")

          _language, attrs = Parser::CodeAttributes.parse(raw, source.path, line)
          if attrs[:glyphs]
            lines[line - 1] = migrate_marker_line(raw, attrs, node.string_content.to_s.lines, source.path, line)
          end
        end
      end
      if offset.zero?
        lines.unshift("---\n", "syntax_version: 1\n", "---\n")
        lines.insert(2, "notes: #{notes}\n") if notes
      else
        note_line = settings.dig(:lines, :notes)
        lines[note_line - 1] = "notes: #{notes}\n" if notes && note_line
        additions = [] #: Array[String]
        additions << "syntax_version: 1\n" unless settings[:syntax_version] == 1
        additions << "notes: #{notes}\n" if notes && !note_line
        lines.insert(offset - 1, *additions)
      end
      lines.join
    end

    def self.replace(source, text)
      raise UsageError, "migrate requires the original file, not a symbolic link" if File.symlink?(source.path)

      Tempfile.create(".suada-migrate-", source.dir) do |file|
        file.chmod(File.stat(source.path).mode & 0o777)
        file.write(text)
        file.close
        File.rename(file.path, source.path)
      end
    end

    def self.migrate_marker_line(raw, attrs, code, path, line)
      raw.sub(/\{(.*)\}/) do
        scanner = StringScanner.new(Regexp.last_match(1).to_s)
        body = +"{"
        until scanner.eos?
          body << scanner.scan(/\s+/).to_s
          break if scanner.eos?

          name = scanner.scan(Attributes::NAME) || raise
          body << name
          next unless scanner.scan(/=/)

          token = scanner.scan(Attributes::DOUBLE) || scanner.scan(Attributes::SINGLE) || scanner.scan(Attributes::BARE) || raise
          spec = attrs[name.to_sym]
          if name.start_with?("mark-") && spec.is_a?(String) && Motion::Glyphs::COLUMNS.match?(spec)
            migrated = spec.split.map { |range| migrate_range(range, code, path, line) }.join(" ")
            quote = token.start_with?("'", '"') ? token[0].to_s : ""
            token = "#{quote}#{migrated}#{quote}"
          end
          body << "=" << token
        end
        body << "}"
      end
    end

    def self.migrate_range(range, code, path, line)
      columns = range.split(/[:-]/).map(&:to_i)
      row = columns.fetch(0)
      first = columns.fetch(1)
      last = columns.fetch(2, first)
      text = code[row - 1].to_s.chomp if row.positive?
      unless text && first.between?(1, last) && last <= text.size
        raise BuildError.new(kind: :motion, file: path, line:, message: "legacy marker '#{range}' is out of range",
                             help: "check the original code-point columns before migrating")
      end

      endpoints = [] #: Array[Integer]
      offset = 0
      text.grapheme_clusters.each { |cluster| endpoints << (offset += cluster.size) }
      left = endpoints.bsearch_index { |end_at| end_at >= first } || raise
      right = endpoints.bsearch_index { |end_at| end_at >= last } || raise
      left == right ? "#{row}:#{left + 1}" : "#{row}:#{left + 1}-#{right + 1}"
    end
    private_class_method :migrate_marker_line, :migrate_range
  end
end
