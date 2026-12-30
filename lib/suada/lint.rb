# frozen_string_literal: true

require "psych"
require_relative "browser_output"
require_relative "stylesheet_check"

module Suada
  module Lint
    RULES = {
      "overflow" => ["SU0801", "error", "shorten the content, divide the slide or set a smaller font_size for it"],
      "min-font-size" => ["SU0802", "warning", "increase text to at least 24px at 1280px canvas width"],
      "contrast" => ["SU0803", "warning", "increase text contrast to at least 4.5:1"],
      "missing-alt" => ["SU0804", "warning", "add a description to the image's Markdown alt text"],
      "word-count" => ["SU0805", "warning", "put details into notes or divide the step"],
      "font-not-loaded" => ["SU0806", "warning", "install the font or include it with the theme"],
      "unused-layout" => ["SU0807", "warning", "remove the unused layout or select it on a slide"],
      "heavy-motion" => ["SU0808", "warning", "split up the animated text"],
      "heavy-image" => ["SU0821", "warning", "resize it to about twice its size on the slide, or save it as JPEG or WebP"],
      "lost-text" => ["SU0822", "warning", "write \\| for a bar inside a table cell, or add a column to the heading row"],
      "moved-text" => ["SU0823", "warning", "put the text into ::: {slot=below}, or write <!-- {\"layout\":\"stack\"} --> to keep the order"],
      "reserved-area" => ["SU0814", "warning", "move the content above the reserved screen area"],
      "broken-link" => ["SU0815", "warning", "link to a slide key in this deck"],
      "numbered-link" => ["SU0820", "warning", "give the slide a key of its own"],
      "visible-note" => ["SU0816", "warning", "write speaker notes in an HTML comment such as <!-- Mention the date. -->"],
      "visible-markup" => ["SU0819", "warning", "remove the syntax of another tool"],
      "ignored-directive" => ["SU0817", "warning", 'write slide settings as JSON, such as <!-- {"layout":"center","footer":false} -->'],
      "broken-style" => ["SU0824", "warning", "correct this line of the CSS, because browsers skip what they cannot read"],
      "replaced-styles" => ["SU0818", "warning", "set theme: light in the frontmatter to keep the built-in styles and add yours"]
    }.freeze
    HEAVY_IMAGE = 2_000_000
    # Marp and reveal.js read these comments as settings. Here they are speaker notes.
    DIRECTIVE = /\A(_[a-z]+|class|paginate|background(?:Color|Image)|header|footer|layout|transition|\.(?:slide|element))\s*:/i

    # Without its braces, a page setting is a speaker note.
    BARE_SETTING = /\A["'“](#{Parser::PageSettings::KEYS.join('|')})["'”]\s*:/

    VISIBLE_NOTE = /\A\s*(notes?:|\?\?\?|\^(?=\s))/i
    BROKEN_COMMENT = /<!-[^\n]{0,40}/
    # The syntax of other tools, and a pattern that finds slides worth parsing in the HTML.
    MARKUP = /\A[:：]{3}[^\n]*|\A(?:--|[－ー―—–]{3,}|(?:\+\+|＋{2,})(?:\s*[{｛][^\n]*)?|\. \. \.|::\w+::)\z|\A\[fit\]|\{\{<.*?>\}\}|\{[.#][\w-][^{}]*\}\z|\[\^[\w-]+\]|!\[[^\]]*\]\([^)]+\)|(?<!\))\{(?:width|height)=[^{}]*\}/
    # Markdown with a small mistake stays on the slide as it is.
    SLIP = /!\[\[[^\]\n]+\]\]|\A＃+[ \u3000][^\n]*|\A\|(?:[^\n|]*\|){2,}\s*?$|\A(?:\#{2,6}[^\s#]|\#{1,6}\u3000)[^\n]*|\*\*(?:[ \u3000][^*\n]*|[^*\n]*[ \u3000])\*\*|\[(?!\d+\])[^\]\n]+\] (?:\(https?:[^)\s]+\)|\{[a-z]+=[^{}\n]*\})/
    SUSPECT = /\{\{&lt;|&lt;!-|\{[.#]|\{(?:width|height)=|\[\^|!\[|\*\*|\] [({]|<(?:p|h[1-6])\b[^>]*>(?:\s*<[^>]*>)*\s*(?:\||[#＃]|[:：]{3}|\[fit\]|--|[－ー―—–]{3}|\+\+|＋|\. \. \.|::\w+::|notes?(?:<[^>]*>)*:|\?\?\?|\^)/i

    # Lines that look like a list but are not one to Markdown. It puts them into one line.
    BULLET = /\A([ \t\u3000]*)(?:[・•●◦]|-(?=[^\s\d>-])|(\d+|[０-９]+)(?:[．、]|[.)）](?=[^\s\d])))[ \u3000]*/
    HARD_BREAK = /(?: {2}|\\|<br ?\/?>)$/i
    # The LaTeX signs for formulas. The brackets lose their backslashes on the slide.
    LATEX = /\\\[(?:(?!\\\]|\n\s*\n).)*\\\]|\\\((?:(?!\\\)|\n).)*\\\)/m

    # "[Note]: Free" is a link definition to Markdown. A web address, a file name or "#" shows that the author wanted one.
    DEFINITION = /^[ \t>]*(?:[-*+][ \t]+|\d+[.)][ \t]+)?(\[[^\]^\n][^\]\n]*\]):[ \t]*\n?[ \t]*(?!\w+:|\S*[\/#<]|\S*\.[a-z]\w*$)(\S+)[ \t]*$/i

    # "Meetup #3" loses its end in YAML. A space after the sign shows that the author wanted a comment.
    COMMENT = /\A(#{Frontmatter::TEXT.join('|')}):\s+(?!["'|>#])\S.*?\s(#\S.*?)\s*\z/

    def self.run(deck, path, projection: nil, measurements: nil)
      plugin_rules = deck.plugins.hooks.fetch(:lint).keys
      configuration(path, plugin_rules)
      script = File.read(File.join(__dir__ || raise, "assets", "lint.js")).gsub(/^export /, "")
      rows = BrowserOutput.with_page(deck, path, "all") do |page, width, _height|
        builtins = page.evaluate(<<~JS) #: Array[row]
          (async () => {
            #{script}
            const slides = [...document.querySelectorAll(".suada-page > .suada-slide")];
            await loadPhotos(slides);
            return slides.flatMap(slide =>
              inspectSlide(slide, #{width}, #{JSON.generate(projection || {})}, #{!measurements.nil?}));
          })()
        JS
        if measurements
          measurements.concat(builtins)
          compare_modes(page, measurements)
          measurements.each do |row|
            key = row["key"]
            row["file"] = deck.files.fetch(key, deck.path) if key
          end
        end
        builtins = builtins.select { |item| item["status"] == "fail" }.uniq { |item| item.values_at("key", "step", "rule") }
        plugin_rules.each do |rule|
          findings = deck.plugins.run(:lint, rule, page)
          unless findings.is_a?(Array) && findings.all? { |item| item.is_a?(Hash) && item["message"].is_a?(String) }
            raise BuildError.plugin(path, nil, "lint '#{rule}' must return an array of findings with message strings")
          end
          findings.each { |finding| builtins << finding.merge("rule" => rule) }
        end
        builtins
      end #: Array[row]
      report(rows + static_rows(deck), deck)
    end

    # The findings that need no browser. An editor passes the text of files that are not saved yet.
    def self.static(deck, unsaved = {}) = report(static_rows(deck, unsaved), deck)

    def self.static_rows(deck, unsaved = {})
      rows = source_rows(deck, unsaved)
      used = deck.slides.flat_map { |slide| slide.steps.map(&:layout) }.uniq
      root = File.join(File.dirname(File.expand_path(deck.path)), "")
      own, shared = deck.layouts.partition { |layout| File.expand_path(layout.file).start_with?(root) }
      # The built-in layouts depend on the built-in styles.
      if shared.any? { |layout| used.include?(layout.name) } && !deck.css.include?(".suada-slide")
        rows << { "rule" => "replaced-styles", "message" => "the deck's CSS replaces the styles of the built-in layouts" }
      end
      if File.file?("#{root}suada.yaml") && !File.file?("#{root}suada.yml")
        rows << { "rule" => "ignored-directive", "message" => "suada.yaml has no effect", "help" => "rename it to suada.yml" }
      end
      # A deck cannot remove a layout that comes from Suada or a theme gem.
      own.each do |layout|
        next if used.include?(layout.name)

        rows << { "rule" => "unused-layout", "message" => "layout '#{layout.name}' is not used", "file" => layout.file }
      end
      rows.concat(broken_styles(deck, root, unsaved))
    end
    private_class_method :static_rows

    def self.report(rows, deck)
      severities = configuration(deck.path, deck.plugins.hooks.fetch(:lint).keys)
      rows.uniq.filter_map do |row|
        rule = row.fetch("rule")
        code, default, help = RULES.fetch(rule) { ["SU0800", "warning", "check the #{rule} plugin rule"] }
        severity = severities.fetch(rule, default)
        next if severity == "off"

        key = row["key"]
        file = key ? deck.files.fetch(key, deck.path) : deck.path
        BuildError.new(kind: :lint, code:, severity:, message: row.fetch("message"), help: row.fetch("help", help),
                       file: row["file"] || file, line: row["line"], slide_number: row["slide"],
                       slide_key: row["key"], step_number: row["step"])
      end
    end
    private_class_method :report

    # The findings that need no browser and belong to a slide.
    def self.source_rows(deck, unsaved = {})
      rows = [] #: Array[row]
      deck.slides.each do |slide|
        slide.speaker_notes.each do |note|
          if note.text.include?("<!--")
            rows << { "rule" => "lost-text", "message" => "the comment hides everything up to the end of the next comment", "help" => "end the comment with -->",
                      "line" => note.line, "key" => slide.key, "slide" => slide.number, "step" => note.step }
          end
          next unless (name = note.text[DIRECTIVE, 1] || note.text[BARE_SETTING, 1])

          rows << { "rule" => "ignored-directive", "message" => "'#{name}' has no effect and becomes a speaker note", "line" => note.line,
                    "key" => slide.key, "slide" => slide.number, "step" => note.step }
        end
      end
      rows.concat(visible_syntax(deck, unsaved))
      CompilationContext.broken_links(deck) do |error|
        slide = deck.slides.find { |item| item.key == error.slide_key } || raise
        rows << { "rule" => error.code == "SU0820" ? "numbered-link" : "broken-link", "message" => error.message, "help" => error.help, "file" => error.file || deck.path,
                  "line" => error.line, "key" => slide.key, "slide" => slide.number, "step" => error.step_number || 1 }
      end
      rows.concat(moved_text(deck), heavy_images(deck), [deck.path, *deck.files.values].uniq.flat_map { |file| lost_text(file, unsaved[file], deck.settings[:breaks]) })
    end

    # Notes and markup of other tools that the audience can see.
    def self.visible_syntax(deck, unsaved)
      rows = [] #: Array[row]
      deck.slides.each do |slide|
        next unless SUSPECT.match?(slide.html)

        file = deck.files.fetch(slide.key, deck.path)
        lines = (unsaved[file] ? Source.from_text(file, unsaved[file].to_s) : Source.read(file)).lines
        starts = deck.origins.select { |row| row["position"]["key"] == slide.key }.group_by { |row| row["position"]["step"] }
        Nokogiri::HTML5.fragment(slide.html).css("section[data-step]").each do |step|
          number = step["data-step"].to_i
          first = starts.fetch(number, []).map { |row| row["declaredAt"]["line"] }.min || 1
          step.css("p, h1, h2, h3, h4, h5, h6").each do |node|
            rule, texts = visible_text(node)
            texts.each do |shown|
              found = lines.each_index.find { |index| index >= first - 1 && lines.fetch(index).include?(shown) }
              line = found ? found + 1 : first
              note = rule == "visible-note" && !shown.start_with?("<!-")
              message = "the audience can see #{'the text after ' if note}'#{shown}'"
              next if rows.any? { |row| row["key"] == slide.key && row["message"] == message && row["line"] == line }

              rows << { "rule" => rule, "message" => message, "help" => note ? RULES.fetch(rule).fetch(2) : markup_help(shown),
                        "line" => line, "key" => slide.key, "slide" => slide.number, "step" => number }
            end
          end
        end
      end
      rows
    end

    def self.visible_text(node)
      text = node.text.strip
      note = text[VISIBLE_NOTE, 1]
      return ["visible-note", [note]] if note && node.name == "p" && node.ancestors.to_a.none? { |parent| %w[li blockquote dd].include?(parent.name) }

      return ["visible-markup", []] if node.at_css("code")

      (comment = text[BROKEN_COMMENT]) ? ["visible-note", [comment]] : ["visible-markup", [MARKUP, SLIP].flat_map { |pattern| text.scan(pattern).map(&:to_s) }]
    end

    def self.markup_help(shown)
      case shown
      when /\A<!-/ then "put the comment on its own line, between <!-- and -->"
      when /\A\|/ then "write a row such as | --- | --- | below the heading row, with as many columns"
      when /\A#/ then "put a normal space after the # signs"
      when /\A＃/ then "write # with a normal space after it"
      when /\A!\[\[(.+?)(?:\|.*)?\]\]/ then "write ![](#{$1.to_s.gsub(' ', '%20')})"
      when /\A\*\*/ then "remove the spaces just inside the ** signs"
      when /\A\[[^\^\]][^\]]*\] / then "remove the space between ] and #{shown[/\] (.)/, 1]}"
      when /\A\{\{/ then "write what it stands for"
      when /\A!\[.* =(\d+)x\d*\)\z/ then "write the size after the image, as in ![Chart](chart.png){width=#{$1}px}"
      when /\A!\[/ then "write %20 for each space in the file name, as in ![Chart](my%20chart.png)"
      when /\A\{(?:width|height)/ then "put it right after the image, without a space, as in ![Chart](chart.png){width=50%}"
      when /\A\{/ then 'remove it, or set a layout such as <!-- {"layout":"center"} -->'
      when "[fit]" then "remove it"
      when /\A\[\^/ then "write the footnote as #{shown}: Text on the same slide"
      when /\A[:：]{3}/ then "write ::: with ASCII colons at the start of the line"
      when /\A::/ then 'set <!-- {"layout":"columns"} --> and put the content in ::: {slot=left} and ::: {slot=right}'
      else "write +++ {carry} for a new step or --- for a new slide"
      end
    end
    private_class_method :visible_syntax, :visible_text, :markup_help

    # Markdown drops the cells beyond the last column, and the footnotes and link definitions that no text refers to.
    # Suada shows the title of an image as its caption, but not in the middle of text.
    def self.lost_text(file, unsaved = nil, breaks = false)
      lines = (unsaved ? Source.from_text(file, unsaved) : Source.read(file)).lines
      rows = [] #: Array[row]
      code = Set.new #: Set[Integer]
      shown = Set.new #: Set[Integer]
      settings = lines.first&.chomp == "---" ? (lines.drop(1).index { |line| line.chomp == "---" } || 0) + 2 : 0
      if lines.first&.chomp == "---"
        lines.drop(1).take_while { |line| line.chomp != "---" }.each_with_index do |line, index|
          name, hidden = COMMENT.match(line)&.captures
          next unless name && hidden

          rows << { "rule" => "lost-text", "message" => "YAML reads '#{hidden}' as a comment, so it is not part of the #{name}", "file" => file, "line" => index + 2, "help" => Frontmatter.rewrite(line).to_s }
        end
      end
      document = Commonmarker.parse(lines.join, options: { extension: Parser::EXTENSIONS })
      visit(document, lines.any? { |line| line.include?("![") }) do |node|
        type = node.type
        next unless %i[code_block html_block image table heading].include?(type)

        position = node.source_position
        code.merge(position[:start_line]..position[:end_line]) if %i[code_block html_block].include?(type)
        if type == :image && !node.title.empty? && inline?(node)
          rows << { "rule" => "lost-text", "message" => "an image inside text does not show its caption '#{node.title}'", "file" => file,
                    "line" => position[:start_line], "help" => "put the image in a paragraph of its own, or write the caption as text" }
        end
        if type == :heading && position[:start_line] > settings && lines.fetch(position[:end_line] - 1).chomp == "---"
          rows << { "rule" => "ignored-directive", "message" => "the '---' makes a heading of the text above it and starts no slide", "file" => file,
                    "line" => position[:end_line], "help" => "leave a blank line above ---, or write ## before a heading" }
        end
        next unless type == :table

        width = node.first.to_a.size
        node.each do |row|
          line = row.source_position[:start_line]
          text = lines.fetch(line - 1).byteslice((position[:start_column] - 1)..).to_s.strip
          cells = text.delete_prefix("|").sub(/(?<!\\)\|\z/, "").split(/(?<!\\)\|/, -1)
          next unless cells.size > width

          rows << { "rule" => "lost-text", "message" => "the table does not show '#{cells.drop(width).join('|').strip}'", "file" => file, "line" => line }
        end
      end
      text = lines.each_with_index.map { |line, index| code.include?(index + 1) ? "\n" : line }
      rows.concat(source_slips(file, text.each_with_index.map { |line, index| index < settings ? "\n" : line }.join, breaks))
      separators = document.select { |node| node.type == :thematic_break }.to_set { |node| node.source_position[:start_line] }
      # Every slide has its own footnotes.
      text.each_with_index.slice_before { |_, index| separators.include?(index + 1) }.each do |slide|
        labels = slide.map { |line, _| line[/\A {0,3}\[\^([^\]\s]+)\]:/, 1] }
        names = labels.map { |label| label&.downcase }
        content = slide.map(&:first).join.downcase
        labels.each_with_index do |name, index|
          next unless name

          line = slide.fetch(index).last + 1
          if content.scan("[^#{name.downcase}]").size == names.count(name.downcase)
            rows << { "rule" => "lost-text", "message" => "no text refers to footnote '#{name}', so it does not appear", "file" => file, "line" => line,
                      "help" => "write [^#{name}] where the text refers to it, or remove the footnote" }
          elsif names.index(name.downcase) != index
            rows << { "rule" => "lost-text", "message" => "the slide already has a footnote '#{name}', so this one does not appear", "file" => file,
                      "line" => line, "help" => "give this footnote another name" }
          end
        end
      end
      source = text.join
      source.scan(DEFINITION) do |label, words|
        line = source.byteslice(0, Regexp.last_match&.byteoffset(1)&.first || raise).to_s.count("\n") + 1
        if shown.empty?
          document.walk { |node| shown << node.source_position[:start_line] if node.type == :text }
        end
        next if shown.include?(line) || source.scan(label.to_s).size > 1

        rows << { "rule" => "lost-text", "message" => "Markdown reads '#{label}: #{words}' as a link definition, so it does not appear", "file" => file,
                  "line" => line, "help" => "write \\#{label}: #{words}" }
      end
      rows
    end

    # Lists and formulas that Markdown reads as plain text.
    def self.source_slips(file, source, breaks)
      source = source.gsub(/\$\$.*?\$\$/m) { |formula| "\n" * formula.count("\n") }
      rows = [] #: Array[row]
      source.lines.each_with_index.chunk_while { |(line, _), (other, _)| line.match?(BULLET) && other.match?(BULLET) && !line.chomp.match?(HARD_BREAK) }.each do |run|
        next if breaks || run.one?

        line, index = run.fetch(0)
        number = line[BULLET, 2]
        rows << { "rule" => "visible-markup", "message" => "the lines from '#{line.strip}' become one line", "file" => file, "line" => index + 1,
                  "help" => "start each line with #{number ? '1.' : '-'} and a normal space" }
      end
      source.scan(LATEX) do |formula|
        shown = formula.to_s
        before = Regexp.last_match&.pre_match.to_s
        next unless shown[2..-3].to_s.match?(/[\\^_=]/) && before[/[^\n]*\z/].to_s.count("`").even?

        sign = shown.start_with?("\\[") ? "$$" : "$"
        rows << { "rule" => "visible-markup", "message" => "the audience can see '#{shown.lines.fetch(0).strip}' instead of a formula", "file" => file,
                  "line" => before.count("\n") + 1, "help" => "put the formula between #{sign} and #{sign}" }
      end
      rows
    end
    private_class_method :source_slips

    # Visiting each word and table cell is slow, and only images need it.
    def self.visit(node, inline, &block)
      node.each do |child|
        yield child
        visit(child, inline, &block) if inline || !%i[paragraph heading table].include?(child.type)
      end
    end

    def self.inline?(image)
      parent = image.parent || raise
      item = parent.type == :link ? parent : image
      paragraph = item.parent || raise
      return true unless paragraph.type == :paragraph && paragraph.parent&.type == :document

      line = image.source_position[:start_line]
      paragraph.any? do |node|
        node.source_position[:start_line] == line && !%i[image link softbreak].include?(node.type) && !(node.type == :text && node.string_content.strip.empty?)
      end
    end
    private_class_method :lost_text, :visit, :inline?

    def self.broken_styles(deck, root, unsaved = {})
      files = deck.inputs.select { |file| file.end_with?(".css") && File.expand_path(file).start_with?(root) }
      files.flat_map do |file|
        StylesheetCheck.run(unsaved[file] || AssetResolver.read(file)).map { |line, message| { "rule" => "broken-style", "message" => message, "file" => file, "line" => line } }
      end
    end
    private_class_method :broken_styles

    # The layouts with a slot for text below the code and the images show all other text above them.
    def self.moved_text(deck)
      layouts = deck.layouts.select { |layout| layout.slots.key?("below") }.map(&:name)
      origins = deck.origins.group_by { |row| row["position"].values_at("key", "step") }
      deck.slides.flat_map do |slide|
        rows = slide.steps.filter_map do |step|
          next unless layouts.include?(step.layout)

          lines = origins.fetch([slide.key, step.number], []).group_by { |row| row["position"]["slot"] }.transform_values { |blocks| blocks.map { |row| row["declaredAt"]["line"] } }
          slot, first = lines.slice("code", "image", "media").transform_values(&:min).min_by(&:last)
          line = lines.fetch("body", []).find { |number| first && number > first }
          next unless line

          { "rule" => "moved-text", "message" => "this text comes after the #{slot} in the Markdown, but the slide shows it above", "line" => line,
            "key" => slide.key, "slide" => slide.number, "step" => step.number } #: row
        end
        rows.first(1)
      end
    end
    private_class_method :moved_text

    # Each image counts once, on the first step that shows it.
    def self.heavy_images(deck)
      deck.assets.filter_map do |name, source|
        size = File.size?(source)
        next unless size && size > HEAVY_IMAGE && source.match?(/\.(?:png|jpe?g|gif|webp|svg)\z/i)

        url = "assets/#{URI.encode_uri_component(File.basename(name))}"
        slide = deck.slides.find { |item| item.include?(url) }
        step = slide&.steps&.find { |item| item.html.include?(url) }
        next unless slide && step

        origins = deck.origins.select { |row| row["position"].values_at("key", "step") == [slide.key, step.number] }
        origin = origins.find { |row| row["kind"] == "image" } || origins.first
        { "rule" => "heavy-image", "message" => "#{File.basename(source)} is #{(size / 1_000_000.0).round(1)} MB",
          "line" => origin&.dig("declaredAt", "line"), "key" => slide.key, "slide" => slide.number, "step" => step.number }
      end
    end
    private_class_method :heavy_images

    # The rules that preview applies to the slide on screen.
    def self.advice(path)
      severities = begin
        configuration(path)
      rescue UsageError
        {} #: Hash[String, String]
      end
      RULES.reject { |rule, _| severities[rule] == "off" }.transform_values { |_, _, help| help }
    end

    def self.compare_modes(page, measurements)
      page.evaluate(<<~JS)
        window.suadaVisible = [...document.querySelectorAll(".suada-slide *")].filter(element =>
          [...element.childNodes].some(node => node.nodeType === Node.TEXT_NODE && node.textContent.trim()) &&
          element.checkVisibility({opacityProperty: true, visibilityProperty: true}));
        true
      JS
      %w[reduced print].each do |mode|
        features = [{ name: "prefers-reduced-motion", value: mode == "reduced" ? "reduce" : "no-preference" }]
        page.command("Emulation.setEmulatedMedia", media: mode == "print" ? "print" : "screen", features:)
        measurements.concat(page.evaluate(<<~JS))
          window.suadaVisible.filter(element => !element.checkVisibility({opacityProperty: true, visibilityProperty: true}))
            .map(element => {
              const slide = element.closest(".suada-slide");
              return {rule: "content-loss", status: "fail", mode: "#{mode}", message: "text hidden in #{mode} mode",
                key: slide.dataset.slideKey, step: Number(slide.dataset.step), target: element.closest("[data-k]")?.dataset.k,
                line: Number(element.closest("[data-suada-line]")?.dataset.suadaLine) || null};
            })
        JS
      end
      page.command("Emulation.setEmulatedMedia", media: "")
    end
    private_class_method :compare_modes

    def self.configuration(path, plugin_rules = [])
      config = File.join(File.dirname(File.expand_path(path)), "suada.yml")
      result = {} #: Hash[String, String]
      return result unless File.file?(config)

      document = Psych.safe_load(File.read(config)) #: Object
      raise UsageError, "suada.yml must contain a mapping" unless document.is_a?(Hash)

      values = document.fetch("lint", result)
      raise UsageError, "suada.yml lint must contain a mapping" unless values.is_a?(Hash)

      values.each do |name, severity|
        rules = RULES.keys + plugin_rules
        raise UsageError, "unknown lint rule in suada.yml: #{name}\n#{Hint.near(name.to_s, rules, "")}".strip unless rules.include?(name)

        severity = "off" if severity == false # YAML reads an unquoted off as false.
        raise UsageError, "set '#{name}' to error, warning or off in suada.yml" unless %w[error warning off].include?(severity)

        result[name] = severity
      end
      result
    rescue Psych::Exception => e
      raise UsageError, "invalid suada.yml: #{e.message}"
    end
    private_class_method :configuration
  end
end
