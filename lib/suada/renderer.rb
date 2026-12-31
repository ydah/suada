# frozen_string_literal: true

require "cgi/escape"
require_relative "image_resolver"
require_relative "motion/glyphs"
require_relative "code_comparison"
require_relative "language"

module Suada
  module Renderer
    class Slide < Data.define(:key, :number, :index, :speaker_notes, :settings, :title, :layout, :steps)
      def notes = speaker_notes.map(&:text).join("\n\n")
      def html = steps.map(&:html).join
      def include?(markup) = steps.any? { |step| step.html.include?(markup) }
    end
    Step = Data.define(:number, :html, :auto, :transition, :fx, :layout)
    Bindings = Data.define(:total, :title, :author, :date, :sections)
    module_function

    def deck_bindings(checked)
      return unless checked.settings[:page_numbers] == "total" || checked.settings[:progress] || checked.slides.any?(&:binds_values?)

      first = checked.slides.first
      items = first&.assigned&.fetch("title", []).to_a
      title = items.filter_map { |part| part.text if part.is_a?(Fragment::Heading) }.join(" ")
      title = checked.settings.fetch(:title, title)
      Bindings.new(checked.parsed.slides.size, title, checked.settings[:author].to_s, checked.settings[:date].to_s,
                   checked.settings.fetch(:sections, []).map { |entry| entry.merge("key" => checked.parsed.slides.fetch(entry.fetch("start")).key) })
    end

    def render_slide(source, frames, index, path, images, settings, keyer, preview: false, bindings: nil)
      title = nil
      steps = frames.map do |frame|
        step = frame.step
        transition = step.attrs.fetch(:transition) do
          step.number == 1 ? source.settings.fetch(:transition, settings.fetch(:transition, "cut")) : "morph"
        end
        root = slide_html(frame, index, path, images, preview:)
        add_footer(root, index, settings, images, frame, bindings) unless source.settings[:footer] == false
        root["data-step"] = step.number.to_s
        root["data-steps"] = frames.size.to_s
        root["data-transition"] = transition
        root["data-auto"] = step.attrs[:auto].to_s if step.attrs[:auto]
        root["data-stagger"] = step.attrs[:stagger].to_s if step.attrs[:stagger]
        heading = if frame.components.empty?
                    root.at_css(".slot-title")
                  else
                    root.css(".slot-title").find { |node| node.ancestors.none? { |ancestor| ancestor.key?("data-component") } }
                  end
        step_title = heading&.text.to_s.tr("\n", " ")
        if bindings && frame.binds_values?
          bind_values(root, step_title, index, bindings)
          if root.at_css("[data-agenda]:empty")
            raise BuildError.for_frame(frame, path, :accepts, step.line, "the agenda has no sections to list",
                                       'add <!-- {"section":"Introduction"} --> to the first slide of the deck and of each section')
          end
        end
        keyer.apply(root, frame, transition)
        if preview
          root["data-suada-line"] = frame.step.line.to_s
          root.css("[data-suada-source]").each do |node|
            node["data-suada-line"] = node["data-suada-source"].to_s
            node.remove_attribute("data-suada-source")
          end
        end
        title ||= step_title
        Step.new(step.number, root.to_html, step.attrs[:auto], transition, nil, frame.layout.name)
      end
      Slide.new(source.key, source.number, index, source.speaker_notes, source.settings,
                title.to_s, steps.fetch(0).layout, steps.freeze)
    end

    def add_footer(root, index, settings, images, frame, bindings)
      root.add_child(%(<div class="suada-progress" style="width:#{(100.0 * (index + 1) / bindings.total).round(2)}%"></div>)) if settings[:progress] && bindings
      page = %(<span class="suada-page-number">#{index + 1}#{" / #{bindings&.total}" if settings[:page_numbers] == "total"}</span>) if settings[:page_numbers]
      logo = %(<img class="suada-logo" alt="" src="#{images.resolve(settings[:logo], settings.dig(:lines, :logo), frame)}">) if settings[:logo]
      return unless page || logo || settings[:footer]

      root.add_child(%(<footer class="suada-footer">#{logo}<span>#{CGI.escapeHTML(settings[:footer].to_s)}</span>#{page}</footer>))
    end

    def bind_values(root, title, index, bindings)
      section = bindings.sections.find { |entry| entry.fetch("start") <= index && index <= entry.fetch("end") }
      values = { "page" => (index + 1).to_s, "total" => bindings.total.to_s, "section" => section&.fetch("name").to_s,
                 "title" => title, "deck-title" => bindings.title, "author" => bindings.author, "date" => bindings.date }
      root.css("[data-bind]").each { |node| node.inner_html = CGI.escapeHTML(values.fetch(node["data-bind"].to_s)) }
      items = bindings.sections.map do |entry|
        current = ' aria-current="true"' if entry == section
        %(<li#{current}><a data-section href="##{entry.fetch('key')}">#{CGI.escapeHTML(entry.fetch('name'))}</a></li>)
      end
      root.css("[data-agenda]").each { |list| list.inner_html = items.join }
    end

    def slide_html(slide, index, path, images, preview: false)
      section = slide.layout.copy_section || raise
      section.add_class("suada-slide")
      section["data-slide-key"] = slide.source.key
      section["data-slide-index"] = index.to_s
      section["data-layout"] = slide.layout.name
      section["data-variant"] = slide.source.settings[:variant] if slide.source.settings[:variant]
      background = slide.source.settings[:background]
      if background && Parser::PageSettings::COLOR.match?(background)
        add_style(section, "--suada-background:#{background};background:#{background}")
        section["data-backdrop"] = dark?(background) ? "dark" : "light"
      elsif background
        url = images.resolve(background, slide.source.settings.fetch(:line), slide)
        add_style(section, %(background-image:url("#{url}");background-size:cover;background-position:center))
        section["data-dim-background"] = "" if slide.source.settings[:dim]
      end
      if (widths = slide.source.settings[:widths])
        columns = widths.split(":").map { |share| "minmax(0,#{share}fr)" }.join(" ")
        add_style(section, "--suada-widths:#{columns}")
      end
      font_size = slide.source.settings[:font_size]
      add_style(section, "font-size:#{font_size}px") if font_size
      fill_slots(section, slide, path, images, preview:)
      columns = slide.columns
      unless columns.empty?
        section.add_class("suada-thirds") if columns.size == 3
        room = (columns.size == 3 ? 23.7 : 25.0) * 32 / (font_size || 32)
        size_columns(section, slide, path, columns, room.to_f)
      end
      section.css(".slot-body > table").each { |table| keep_lines(table) }
      CodeComparison.apply(section, slide, path)
      slide.step.callouts.each do |call|
        node = Nokogiri::XML::Node.new("div", section.document)
        node["class"] = "suada-call"
        node["data-on"] = call.targets.join(" ")
        node["data-tone"] = call.tone if call.tone
        node["data-below"] = "" if call.below
        node["data-suada-line"] = call.line.to_s
        node.inner_html = call.inline_html
        section.add_child(node)
      end
      section.css("img.suada-inline").each do |image|
        image["src"] = images.resolve(image["src"].to_s, image["data-suada-line"].to_i, slide, inline: true)
        image.remove_attribute("data-suada-line")
      end
      scope_footnotes(section, index, slide.step.number) unless slide.source.footnotes.empty?
      section.css("a[href]").each do |link|
        next unless link["href"]&.match?(%r{\Ahttps?:}i)

        link["target"] = "_blank"
        link["rel"] ||= "noopener"
      end
      # A long address in a table would push the other columns together, so it can break at its slashes.
      section.css("td a[href]").each do |link|
        next unless link.children.one? && link.children.first&.text? && link.text.match?(%r{\Ahttps?://\S+\z}i)

        link.inner_html = CGI.escapeHTML(link.text).gsub(%r{(?<=[^:/])/(?=[^/])}, "/<wbr>").gsub(/\?|&amp;/) { |mark| "<wbr>#{mark}" }
      end
      section
    end

    def add_style(section, css)
      section["style"] = [section["style"], css].compact.join(";")
    end

    # Below this luminance, white text has a higher contrast ratio than #20241f.
    def dark?(color)
      digits = color.delete_prefix("#")
      digits = digits.gsub(/./) { |digit| digit * 2 } if digits.size == 3
      red, green, blue = [0, 2, 4].map do |index|
        value = digits[index, 2].to_s.hex / 255.0
        value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055)**2.4
      end
      (0.2126 * red.to_f) + (0.7152 * green.to_f) + (0.0722 * blue.to_f) < 0.2146
    end

    def size_columns(section, slide, path, names, room)
      widths = slide.source.settings[:widths]
      shares = widths ? widths.split(":").map(&:to_i) : names.map { 1 }
      if shares.size != names.size
        raise BuildError.for_frame(slide, path, :parse, slide.source.settings.fetch(:line), "widths '#{widths}' does not fit #{names.size} columns",
                                   "write one number for each column, such as #{names.size == 3 ? '1:2:1' : '2:1'}")
      end
      names.each_with_index { |name, index| keep_words(section, name, room * shares.fetch(index) / shares.sum) }
    end

    # Text in the columns layout breaks anywhere to fit, which lets a long table cell squeeze its neighbors to a few
    # letters. A table keeps its words whole if they fit the 12.3em of a side in the talk theme. The estimate is within
    # 1em of the real width for fonts as wide as Verdana, and the gap between the sides is 1.5em. One of three columns has
    # 7.7em. Chinese and Japanese can wrap after any character, but a column narrower than four is hard to read.
    def keep_words(section, name, limit)
      section.css(".slot-#{name} > table, .slot-#{name} > .suada-matrix > table, .slot-#{name} > .suada-breakdown > table").each do |table|
        columns = table.css("tr").map { |row| row.element_children.map(&:text) }.transpose
        widths = columns.map do |cells|
          words = cells.flat_map { |cell| cell.gsub(Parser::InlineSpans::WIDE, " ").split }
          wide = cells.map { |cell| cell.scan(Parser::InlineSpans::WIDE).size.clamp(0, 4) }
          1.2 + [*wide, *words.map { |word| (word.size * 0.55) + (word.count("A-Zmw@%") * 0.2) }, 0].max
        end
        swatch = table.parent["data-component"] == "breakdown" ? 1.1 : 0
        table.add_class("suada-whole-words") if widths.sum + swatch <= limit
      end
    end

    # Browsers narrow all columns of a table that is too wide, so that even a date breaks. Short columns keep their text
    # on one line if the others still get 5em or their longest word. The style sheet compares the class with the width of
    # the slide, because only it knows the size of the text. Columns of a similar width are treated alike.
    def keep_lines(table)
      columns = table.css("tr").map { |row| row.element_children.to_a }.transpose
      texts = columns.map { |cells| cells.map { |cell| cell.text.strip } }
      widths = texts.map { |cells| cells.map { |text| LineChart.width(text) }.max.to_f + 1.2 }
      return if widths.sum <= 25

      least = texts.map { |cells| [5.0, *cells.flat_map { |text| text.gsub(Parser::InlineSpans::WIDE, " ").split }.map { |word| LineChart.width(word) + 1.2 }].max.to_f }
      columns.zip(widths) do |cells, width|
        need = widths.zip(least).sum(0.0) { |other, minimum| other < width.to_f + 0.5 ? other : minimum }
        next if width.to_f > 8.2 || need > 34

        cells.each { |cell| cell.add_class(need > 25 ? "suada-short-wide" : "suada-short") }
      end
    end

    def fill_slots(section, slide, path, images, preview:)
      empty = slide.layout.slots.keys.select { |name| slide.assigned.fetch(name).empty? }
      nodes = section.css("slot").to_a
      empty -= nodes.filter_map { |slot| slot["name"] if slot.key?("data-omit-empty") }
      section.remove_attribute("data-empty-slots")
      section["data-empty-slots"] = empty.join(" ") unless empty.empty?
      nodes.each do |node|
        name = node["name"]
        items = slide.assigned.fetch(name)
        if items.empty?
          if name == "output" && slide.assigned.values.flatten.any? { |part| part.is_a?(Fragment::Code) && part.attrs[:ruby_wasm] }
            node.replace('<output class="slot-output" aria-live="polite"></output>')
          else
            node.remove
          end
        else
          node.replace(render_slot(slide.layout.slots.fetch(name), items, slide, path, images, preview:))
        end
      end
    end

    def render_component(part, slide, path, images, preview:)
      if (child = slide.components[part])
        root = child.layout.copy_section || raise
        fill_slots(root, child, path, images, preview:)
        if part.key
          root["data-k"] = part.key
          root["data-suada-line"] = part.line.to_s
        end
        root.to_html
      else
        style = Components::STYLES.find { |_, names| names.include?(part.name) }&.first || raise
        html = case style
               when "stopwatch"
                 unless part.children.empty? && !part.active
                   raise BuildError.for_frame(slide, path, :accepts, part.line, "stopwatch takes no content or active attribute",
                                              "use an empty stopwatch group")
                 end
                 '<div class="suada-stopwatch"><button type="button" disabled>00:00</button></div>'
               when "structures" then Structures.render(part, slide, path)
               else
                 rendered = part.children.map { |item| render_block(item, "suada-code", slide, path, images, preview:) }
                 component = case style
                             when "diagram" then Diagram
                             when "interactive" then Interactive
                             else StandardComponents
                             end
                 component.render(part, slide, path, rendered)
               end
        # The slot parses the HTML, so parsing it here too would only take time. Its first tag has no other ">".
        keyed = %( data-k="#{CGI.escapeHTML(part.key)}" data-suada-line="#{part.line}") if part.key
        html.sub(">") { %( data-component="#{part.name}" data-suada-style="#{style}"#{keyed}>) }
      end
    rescue BuildError => e
      raise unless style && e.line == part.line && e.help.start_with?("write ")

      raise BuildError.for_frame(slide, path, e.kind, part.line, e.message, "#{e.help}, as in the example that suada explain #{part.name} shows")
    end

    def scope_footnotes(section, index, step)
      targets = {} #: Hash[String, Nokogiri::XML::Node]
      section.css(".slot-footnotes li[id]").each_with_index do |item, i|
        targets[item["id"] || raise] = item
        item["id"] = "fn-#{index}-#{step}-#{i + 1}"
        item["tabindex"] = "-1"
      end
      section.css("a[data-footnote-ref]").each_with_index do |link, i|
        item = targets.fetch(link["href"].to_s.delete_prefix("#"))
        link["href"] = "##{item['id']}"
        link["id"] = "fnref-#{index}-#{step}-#{i + 1}"
        back = Nokogiri::XML::Node.new("a", section.document)
        back["href"] = "##{link['id']}"
        back["data-footnote-backref"] = ""
        back["aria-label"] = "Back to reference #{i + 1}"
        back.inner_html = "↩"
        target = item.at_css("> p:last-child") || item
        target.add_child(" ")
        target.add_child(back)
      end
    end

    def render_slot(slot, items, slide, path, images, preview: false)
      css_class = "slot-#{slot.name}"
      case slot.accepts
      in :inline
        contents = items.map do |part|
          part => Fragment::Heading
          if preview && items.size > 1
            %(<span data-suada-source="#{part.line}">#{part.inline_html}</span>)
          else
            part.inline_html
          end
        end
        line = %( data-suada-source="#{items.fetch(0).line}") if preview
        %(<span class="#{css_class}"#{line}>#{contents.join}</span>)
      in :blocks | :list | :table | :quote | :component
        blocks = items.map do |part|
          html = part.is_a?(Fragment::Component) ? render_component(part, slide, path, images, preview:) : part.html.to_s
          preview ? html.sub(/\A<[a-z][\w-]*/i) { |tag| %(#{tag} data-suada-source="#{part.line}") } : html
        end
        %(<div class="#{css_class}">#{blocks.join}</div>)
      in :media
        tags = items.map do |part|
          part => Fragment::Media
          render_media(part, slide, images, preview:)
        end
        %(<div class="#{css_class}">#{tags.join}</div>)
      in :image
        tags = items.map do |part|
          part => Fragment::Image
          render_image(part, slide, images, preview:)
        end
        %(<div class="#{css_class}">#{tags.join}</div>)
      in :code
        items.map do |part|
          part => Fragment::Code
          html = render_code(part, css_class, slide, path)
          preview ? html.sub("<pre", %(<pre data-suada-source="#{part.line}")) : html
        end.join
      in Array
        contents = items.map { |part| render_block(part, css_class, slide, path, images, preview:) }
        %(<div class="#{css_class}">#{contents.join}</div>)
      end
    end

    def render_block(part, css_class, slide, path, images, preview:)
      case part
      when Fragment::Component then render_component(part, slide, path, images, preview:)
      when Fragment::Image then render_image(part, slide, images, preview:)
      when Fragment::Media then render_media(part, slide, images, preview:)
      else
        html = part.is_a?(Fragment::Code) ? render_code(part, css_class, slide, path) : part.html.to_s
        preview ? html.sub(/\A<[a-z][\w-]*/i) { |tag| %(#{tag} data-suada-source="#{part.line}") } : html
      end
    end

    def render_image(image, slide, images, preview: false)
      line = %( data-suada-source="#{image.line}") if preview
      src = images.resolve(image.src, image.line, slide)
      if (caption = image.attrs[:caption])
        # Percentages are relative to the slot, so the figure takes them. A height in pixels is the height of the image.
        styles = image.attrs.select { |name, value| name == :width || (name == :height && value.end_with?("%")) }
        style = %( style="#{styles.map { |name, value| "#{name}:#{value}" }.join(';')}") unless styles.empty?
        image = image.with(attrs: image.attrs.except(:caption, *styles.keys).merge(styles.key?(:width) ? { width: "100%" } : {}))
        return figure(render_image(image, slide, images, preview:), caption, style)
      end
      href = image.attrs[:href]
      return image.tag(src, line.to_s) unless href

      # A percentage width is relative to the slot, so the link takes it and the image fills the link.
      width = image.attrs[:width]
      image = image.with(attrs: image.attrs.merge(width: "100%")) if width
      %(<a href="#{href}"#{%( style="width:#{width}") if width}>#{image.tag(src, line.to_s)}</a>)
    end

    def figure(html, caption, style = nil)
      %(<figure class="suada-figure"#{style}>#{html}<figcaption class="suada-caption">#{CGI.escapeHTML(caption)}</figcaption></figure>)
    end

    def render_media(media, slide, images, preview: false)
      extensions = media.element == "video" ? Fragment::Media::VIDEO : Fragment::Media::AUDIO
      src = CGI.escapeHTML(images.resolve(media.src, media.line, slide, extensions:))
      play = " data-play" if media.play
      line = %( data-suada-source="#{media.line}") if preview
      if (image = media.attrs[:poster])
        poster = CGI.escapeHTML(images.resolve(image, media.line, slide))
        attribute = media.element == "video" ? "poster" : "data-poster"
        fallback = %( #{attribute}="#{poster}")
      end
      if (captions = media.attrs[:captions])
        url = images.resolve(captions, media.line, slide, extensions: [".vtt"])
        lang = CGI.escapeHTML(media.attrs.fetch(:lang, "und"))
        track = %(<track kind="captions" src="#{CGI.escapeHTML(url)}" srclang="#{lang}" label="#{lang}" default>)
      end
      html = %(<#{media.element} src="#{src}" aria-label="#{CGI.escapeHTML(media.alt)}" controls preload="none"#{play}#{line}#{fallback}>#{track}</#{media.element}>)
      media.attrs[:caption] ? figure(html, media.attrs[:caption]) : html
    end

    # Steps often show the same code again, and highlighting is the slowest part of a build.
    def highlight(lexer, source)
      recent = @highlighted || []
      found = recent.find { |entry| entry[0] == lexer && entry[1] == source }
      return found[2] if found

      html = Rouge::Formatters::HTML.new.format(lexer.lex(source))
      @highlighted = [[lexer, source, html], *recent.first(7)].freeze
      html
    end

    def render_code(part, css_class, slide, path)
      language = part.lang
      lexer = Language.find(language) if language && !language.empty?
      if part.lang && !lexer
        raise BuildError.for_frame(slide, path, :parse, part.line, "unknown code language '#{part.lang}'",
                                   "choose a Rouge language or omit the language tag")
      end
      html = lexer ? highlight(lexer, part.source) : CGI.escapeHTML(part.source)
      moving = part.attrs[:glyphs] || part.attrs[:compare]
      # Parsing is the slowest part of a code block, so only blocks with moving glyphs go through it here.
      pre = Nokogiri::HTML5.fragment(%(<pre class="#{css_class}"><code>#{html if moving}</code></pre>)).at_css("pre") || raise
      code = pre.at_css("code") || raise
      code["class"] = "language-#{part.lang} highlight" if lexer
      part.attrs.slice(:k, :from, :in, :out, :delay).each { |name, value| pre["data-#{name}"] = value.to_s }
      if (wasm = part.attrs[:ruby_wasm])
        pre["data-ruby-wasm"] = wasm
        pre["data-ruby-worker"] = part.attrs.fetch(:ruby_worker)
        pre["data-ruby-source"] = part.source
        pre["data-ruby-recorded"] = part.attrs[:recorded] if part.attrs[:recorded]
      end
      pre["data-suada-line"] = part.line.to_s unless part.attrs.empty?
      if part.attrs[:glyphs]
        pre["data-suada-glyphs"] = ""
        pre["data-suada-flow"] = "" if part.attrs[:flow]
      end
      pre["data-compare"] = part.attrs[:compare] if part.attrs[:compare]
      # The rest of a wrapped line must start farther right than the line itself. Shorter code fits even in a column.
      longest = part.source.lines.map(&:chomp).max_by(&:size).to_s
      indent = longest[/\A */].to_s.size
      pre["style"] = "--suada-wrap: #{[indent, 8].min + 4}ch" if indent.positive? && longest.size > 24
      Motion::Glyphs.render(code, slide, path, part) if moving
      if part.attrs.keys.intersect?(%i[focus lines diff compare])
        # @type var pieces: Array[[String?, String]]
        pieces = if moving
                   code.children.map { |node| node.text.include?("\n") ? [node["class"], CGI.escapeHTML(node.text)] : [nil, node.to_html] }
                 else
                   html.scan(%r{<span class="([^"]*)">([^<]*)</span>|([^<]+)}).map { |style, inside, plain| [style, (inside || plain).to_s] }
                 end
        html = code_lines(pieces, slide, path, part)
      elsif moving
        html = code.children.to_s
      end
      code.children.each(&:remove)
      title = %(<div class="suada-code-title">#{CGI.escapeHTML(part.attrs[:title])}</div>) if part.attrs[:title]
      url = CGI.escapeHTML(part.attrs[:cite].to_s)
      citation = %(<a class="suada-citation" href="#{url}">#{url}</a>) unless url.empty?
      "#{title}#{pre.to_html.delete_suffix('</code></pre>')}#{html}</code></pre>#{citation}"
    end

    def code_lines(pieces, slide, path, part)
      lines = part.source.lines
      focused = part.attrs[:focus]&.split(",", -1)&.flat_map do |range|
        next (1..lines.size).to_a if range == "all"

        match = /\A([1-9]\d*)(?:-([1-9]\d*))?\z/.match(range)
        first = match&.[](1).to_i
        last = (match&.[](2) || first).to_i
        unless first.between?(1, last) && last <= lines.size
          raise BuildError.for_frame(slide, path, :parse, part.line, "invalid focus range '#{range}'",
                                     "use line numbers or inclusive ranges between 1 and #{lines.size}, such as focus=1,3-4")
        end
        (first..last).to_a
      end

      # Rouge tokens can cross source lines. Close and reopen their style at each newline.
      rows = [+""]
      pieces.each do |style, html|
        html.split("\n", -1).each_with_index do |piece, index|
          rows << +"" if index.positive?
          rows.last << Motion::Glyphs.token_span(style, piece) unless piece.empty?
        end
      end
      lines.map.with_index do |line, index|
        number = index + 1
        attrs = +%(class="suada-code-line")
        attrs << %( data-line-number="#{number}") if part.attrs[:lines]
        attrs << " data-dim" if focused && !focused.include?(number)
        if part.attrs[:diff]
          attrs << ' data-diff="add"' if line.start_with?("+")
          attrs << ' data-diff="delete"' if line.start_with?("-")
        end
        %(<span #{attrs}>#{rows.fetch(index)}</span>#{line.end_with?("\n") ? "\n" : ""})
      end.join
    end
  end
end
