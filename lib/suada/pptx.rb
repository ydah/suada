# frozen_string_literal: true

require_relative "browser_output"
require_relative "editable_pptx"

module Suada
  module Pptx
    PACKAGE = "http://schemas.openxmlformats.org/package/2006"
    OFFICE = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    NS = %(xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="#{OFFICE}")
    GROUP = <<~XML
      <p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>
      <p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/>
      <a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>
    XML
    COLOR_MAP = %(<p:clrMap accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" bg1="lt1" bg2="lt2" tx1="dk1" tx2="dk2" hlink="hlink" folHlink="folHlink"/>)
    CONTENT = "application/vnd.openxmlformats-officedocument.presentationml."

    def self.write(deck, path, target, steps: "all", notes: false, editable: false, mixed: false, report: nil, scale: 1)
      raise UsageError, "--mixed requires --editable" if mixed && !editable
      raise UsageError, "--scale with --editable requires --mixed" if editable && !mixed && scale != 1
      BrowserOutput.check_scale(deck, scale)
      if report && (File.expand_path(target) == File.expand_path(report) || File.symlink?(report) || deck.inputs.any? { |input| File.identical?(input, report) })
        raise UsageError, "choose a separate file for the PowerPoint report"
      end
      pages = [] #: Array[settings]
      begin
        require "zip"
      rescue LoadError
        raise ToolError.gems("PowerPoint export", "ferrum", "rubyzip")
      end
      manifest = Manifest.for(deck)
      width = manifest.fetch(:canvasWidth) * 9525
      height = manifest.fetch(:canvasHeight) * 9525
      BrowserOutput.save_file(target) do |temp|
        Zip::OutputStream.open(temp) do |zip|
          zip.comment = Manifest::PRIVATE_NOTES_MARKER if notes
          parts = {} #: Hash[String, String]
          count = 0
          shown = [] #: Array[Renderer::Slide]
          each_slide(deck, path, steps, editable, width, height, mixed, pages, scale) do |slide, step, xml, images, hyperlinks|
            count += 1
            n = count
            shown << slide
            parts["slides/slide#{n}"] = "slide"
            add(zip, "ppt/slides/slide#{n}.xml", xml)
            links = [["slideLayout", "../slideLayouts/slideLayout1.xml"]]
            images.each_with_index do |image, i|
              name = "image#{n}#{"-#{i + 1}" if i.positive?}.#{image.start_with?("\xFF\xD8".b) ? "jpeg" : "png"}"
              add(zip, "ppt/media/#{name}", image)
              links << ["image", "../media/#{name}"]
            end
            if notes
              parts["notesSlides/notesSlide#{n}"] = "notesSlide"
              add(zip, "ppt/notesSlides/notesSlide#{n}.xml", page("notes", note_shape(BrowserOutput.notes_for(deck, slide, step))))
              relationships(zip, "ppt/notesSlides", "notesSlide#{n}.xml", [["notesMaster", "../notesMasters/notesMaster1.xml"], ["slide", "../slides/slide#{n}.xml"]])
              links << ["notesSlide", "../notesSlides/notesSlide#{n}.xml"]
            end
            relationships(zip, "ppt/slides", "slide#{n}.xml", links + hyperlinks.values)
          end
          masters(zip, parts, notes)
          parts["presentation"] = "presentation.main"
          ids = (1..count).map { |n| %(<p:sldId id="#{255 + n}" r:id="rId#{n + 1}"/>) }.join
          links = [["slideMaster", "slideMasters/slideMaster1.xml"]]
          (1..count).each { |n| links << ["slide", "slides/slide#{n}.xml"] }
          note_master = ""
          if notes
            links << ["notesMaster", "notesMasters/notesMaster1.xml"]
            note_master = %(<p:notesMasterIdLst><p:notesMasterId r:id="rId#{links.length}"/></p:notesMasterIdLst>)
          end
          add(zip, "ppt/presentation.xml", <<~XML)
            <p:presentation #{NS}><p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>
            #{note_master}<p:sldIdLst>#{ids}</p:sldIdLst><p:sldSz cx="#{width}" cy="#{height}"/><p:notesSz cx="6858000" cy="9144000"/>#{sections(deck, shown)}</p:presentation>
          XML
          relationships(zip, "ppt", "presentation.xml", links)
          add(zip, "docProps/core.xml", properties(deck))
          relationships(zip, "", "", [["officeDocument", "ppt/presentation.xml"], ["#{PACKAGE}/relationships/metadata/core-properties", "docProps/core.xml"]])
          overrides = parts.map { |name, kind| %(<Override PartName="/ppt/#{name}.xml" ContentType="#{CONTENT}#{kind}+xml"/>) }
          overrides << %(<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>)
          (1..(notes ? 2 : 1)).each do |n|
            overrides << %(<Override PartName="/ppt/theme/theme#{n}.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/>)
          end
          add(zip, "[Content_Types].xml", <<~XML)
            <Types xmlns="#{PACKAGE}/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
            <Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/><Default Extension="jpeg" ContentType="image/jpeg"/>
            #{overrides.join}</Types>
          XML
          apart { zip.close }
        end
      end
      if report
        BrowserOutput.save_file(report) { |temp| File.write(temp, JSON.pretty_generate(version: "suada.pptx/1", pages:)) }
      end
    end

    # PowerPoint repairs a file whose sections leave out a slide, so list them only if they cover every slide.
    def self.sections(deck, shown)
      groups = shown.each_with_index.group_by do |slide, _|
        deck.settings.fetch(:sections, []).find { |entry| slide.index.between?(entry.fetch("start"), entry.fetch("end")) }
      end
      return "" if groups.empty? || groups.key?(nil)

      items = groups.map do |entry, slides|
        name = entry&.fetch("name").to_s
        id = Digest::SHA256.hexdigest("#{entry&.fetch('start')} #{name}").upcase.unpack("a8a4a4a4a12").join("-")
        ids = slides.map { |_, index| %(<p14:sldId id="#{256 + index}"/>) }.join
        %(<p14:section name="#{CGI.escapeHTML(name)}" id="{#{id}}"><p14:sldIdLst>#{ids}</p14:sldIdLst></p14:section>)
      end
      %(<p:extLst><p:ext uri="{521415D9-36F7-43E2-AB2F-B90AF26B5E84}"><p14:sectionLst xmlns:p14="http://schemas.microsoft.com/office/powerpoint/2010/main">#{items.join}</p14:sectionLst></p:ext></p:extLst>)
    end

    def self.each_slide(deck, path, steps, editable, width, height, mixed, pages, scale)
      destinations = Emitter::Static.destinations(deck, BrowserOutput.selected_steps(deck, steps))
      unless editable
        BrowserOutput.each_image(deck, path, steps:, scale:) do |slide, step, png, browser, index|
          pages << { key: slide.key, step: step.number, mode: "image", losses: ["editable text"] }
          links = {} #: links
          yield slide, step, page("sld", picture(width, height, slide.title) + link_areas(browser, index, links, destinations)), [png], links
        end
        return
      end

      model = Model.from_rendered(deck).slides.to_h { |slide| [slide.key, slide] }
      BrowserOutput.with_page(deck, path, steps) do |browser, w, h|
        previous_text = false
        shown = BrowserOutput.selected_steps(deck, steps).to_a
        morphs = shown.each_with_index.map do |(slide, step), index|
          next false if index.zero?

          previous, previous_step = shown.fetch(index - 1)
          number = steps == "last" ? 1 : step.number
          adjacent = slide.index == previous.index ? step.number == previous_step.number + 1 : slide.index == previous.index + 1
          adjacent && model.fetch(slide.key).steps.fetch(number - 1).transition == "morph"
        end
        shown.each_with_index do |(slide, step), index|
          losses, decorated = browser.evaluate(<<~JS, index) #: [Array[String], bool]
            index => {
              const slide = document.querySelectorAll(".suada-page > .suada-slide")[index];
              // The measuring script turns the marked tables into PowerPoint tables. Others are drawn as text and lines.
              const generates = (node, side) => !["none", "normal"].includes(getComputedStyle(node, side).content);
              const boxed = style => style.backgroundColor !== "rgba(0, 0, 0, 0)" || parseFloat(style.borderTopWidth) > 0;
              for (const table of slide.querySelectorAll("table")) {
                const style = getComputedStyle(table), cells = [...table.querySelectorAll("th, td")];
                // A cell holds only text, so a swatch or the frame of a key would be lost.
                const drawn = [...table.querySelectorAll("*:not(svg *, math *)")].some(node => generates(node, "::before") || generates(node, "::after") ||
                  !node.matches("thead, tbody, tr, th, td, mark, :not(pre) > code") && boxed(getComputedStyle(node)));
                table.toggleAttribute("data-suada-table", style.display === "table" && style.clipPath === "none" && style.borderCollapse === "collapse" && cells.length > 0 && !drawn &&
                  new Set(Array.from(table.rows, row => row.cells.length)).size === 1 && !table.querySelector("table, [data-k]:not(math *)") &&
                  cells.every(cell => cell.colSpan === 1 && cell.rowSpan === 1 && getComputedStyle(cell).display === "table-cell"));
              }
              const losses = ["audio","video"].filter(selector => slide.querySelector(selector));
              const nodes = [slide, ...slide.querySelectorAll("*")], styles = nodes.map(node => getComputedStyle(node));
              // Shapes cannot show these. A small radius, like that of an alert, is not worth a picture.
              const painted = slide.querySelector("input") !== null || styles.some((style, i) => i > 0 && (style.boxShadow !== "none" || parseFloat(style.borderTopLeftRadius) > 8 && boxed(style)));
              const generated = side => nodes.some(node => generates(node, side) &&
                !(side === "::before" && getComputedStyle(node, side).content.startsWith('"') && node.matches(".suada-code-line")));
              // Pictures and the background show a transformed drawing as it is, and a moved text is measured where it is.
              const turned = style => !/^(none|matrix\\(1, 0, 0, 1, .*)$/.test(style.transform) || style.rotate !== "none" || style.scale !== "none";
              if (nodes.some((node, i) => turned(styles[i]) && !node.closest("svg, math") && node.textContent.trim())) losses.push("transform");
              if (slide.querySelector(".suada-code-wall")) losses.push("overlapping text");
              return [losses, painted || generated("::before") || generated("::after") || styles.some(style => style.backgroundImage !== "none")];
            }
          JS
          image = mixed && !losses.empty?
          links = {} #: links
          pages << { key: slide.key, step: step.number, mode: image ? "image" : "editable", losses: }
          if image
            clip = { x: 0, y: index * h, width: w, height: h, scale: }
            png = browser.command("Page.captureScreenshot", format: "png", clip:, captureBeyondViewport: true).fetch("data")
            yield slide, step, page("sld", picture(width, height, slide.title) + link_areas(browser, index, links, destinations)), [png.unpack1("m0")], links
            previous_text = false
            next
          end
          source = model.fetch(slide.key).steps.fetch(step.number - 1)
          still = !morphs[index] && !morphs[index + 1]
          background, shapes, images = EditablePptx.measure(browser, index, source, [scale, 2].max || 2, decorated, still) { |href| hyperlink(href, links, destinations, EditablePptx::LINK_COLOR) }
          transition = previous_text && morphs[index] ? EditablePptx::MORPH : ""
          previous_text = true
          yield slide, step, page("sld", shapes, transition.to_s, "", background), images, links
        end
      end
    end

    # Record the link among the page's relationships and return the element that refers to it.
    def self.hyperlink(href, links, destinations, extension = "")
      index = destinations[href.delete_prefix("#")] if href.start_with?("#")
      return "" unless index || href.match?(/\A(?:https?|mailto):/i)

      _, _, id = links[href] ||= [*(index ? ["slide", "slide#{index + 1}.xml"] : ["hyperlink", CGI.escapeHTML(href)]), "link#{links.size + 1}"]
      %(<a:hlinkClick r:id="#{id}"#{' action="ppaction://hlinksldjump"' if index}>#{extension}</a:hlinkClick>)
    end

    # A shape without a fill may react only on its outline, so cover each link with a fully transparent one.
    def self.link_areas(browser, index, links, destinations)
      areas = browser.evaluate(<<~JS, index) #: Array[area]
        index => {
          const slide = document.querySelectorAll(".suada-page > .suada-slide")[index], frame = slide.getBoundingClientRect();
          return Array.from(slide.querySelectorAll("a[href]")).flatMap(link => Array.from(link.getClientRects(), box =>
            ({href: link.getAttribute("href"), text: link.textContent || link.querySelector("img")?.alt || "", x: box.left - frame.left, y: box.top - frame.top, width: box.width, height: box.height})));
        }
      JS
      areas.each_with_index.filter_map do |area, i|
        link = hyperlink(area.fetch("href"), links, destinations)
        next if link.empty?

        x, y, width, height = [area.fetch("x"), area.fetch("y"), area.fetch("width"), area.fetch("height")].map { |px| (px * 9525).round }
        <<~XML
          <p:sp><p:nvSpPr><p:cNvPr id="#{i + 3}" name="Link #{i + 1}" descr="#{CGI.escapeHTML(area.fetch("text"))}">#{link}</p:cNvPr><p:cNvSpPr/><p:nvPr/></p:nvSpPr>
          <p:spPr><a:xfrm><a:off x="#{x}" y="#{y}"/><a:ext cx="#{width}" cy="#{height}"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom>
          <a:solidFill><a:srgbClr val="FFFFFF"><a:alpha val="0"/></a:srgbClr></a:solidFill><a:ln><a:noFill/></a:ln></p:spPr></p:sp>
        XML
      end.join
    end

    def self.add(zip, name, data)
      entry = Zip::Entry.new("", name)
      # Very large parts still need room for ZIP64 if compression expands them.
      entry.size = data.bytesize if data.bytesize < 0x8000_0000
      apart do
        zip.put_next_entry(entry)
        zip.write(data)
      end
    end

    # A signal or another thread that wakes this one during Zlib's work makes Ruby drop compressed data without an error.
    # Nothing wakes a thread of its own.
    def self.apart(&work)
      thread = Thread.new(&work)
      thread.report_on_exception = false
      thread.value
    end

    def self.properties(deck)
      author, description = deck.settings.values_at(:author, :description).map { |value| CGI.escapeHTML(value.to_s) }
      %(<cp:coreProperties xmlns:cp="#{PACKAGE}/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/">) +
        "<dc:title>#{CGI.escapeHTML(deck.title)}</dc:title><dc:creator>#{author}</dc:creator><dc:description>#{description}</dc:description></cp:coreProperties>"
    end

    def self.relationships(zip, dir, file, links)
      xml = links.each_with_index.map do |(type, dest, id), i|
        %(<Relationship Id="#{id || "rId#{i + 1}"}" Type="#{type.to_s.start_with?("http") ? type : "#{OFFICE}/#{type}"}" Target="#{dest}"#{' TargetMode="External"' if type == "hyperlink"}/>)
      end.join
      add(zip, [dir, "_rels", "#{file}.rels"].reject(&:empty?).join("/"), %(<Relationships xmlns="#{PACKAGE}/relationships">#{xml}</Relationships>))
    end

    def self.page(type, shapes, extra = "", attributes = "", background = "")
      %(<p:#{type} #{NS} #{attributes}><p:cSld>#{background}<p:spTree>#{GROUP}#{shapes}</p:spTree></p:cSld>#{extra}</p:#{type}>)
    end

    def self.masters(zip, parts, notes)
      parts["slideMasters/slideMaster1"] = "slideMaster"
      parts["slideLayouts/slideLayout1"] = "slideLayout"
      layouts = %(<p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst>)
      add(zip, "ppt/slideMasters/slideMaster1.xml", page("sldMaster", "", COLOR_MAP + layouts))
      add(zip, "ppt/slideLayouts/slideLayout1.xml", page("sldLayout", "", "", 'type="blank" preserve="1"'))
      relationships(zip, "ppt/slideMasters", "slideMaster1.xml", [["slideLayout", "../slideLayouts/slideLayout1.xml"], ["theme", "../theme/theme1.xml"]])
      relationships(zip, "ppt/slideLayouts", "slideLayout1.xml", [["slideMaster", "../slideMasters/slideMaster1.xml"]])
      theme = File.read(File.join(__dir__ || raise, "assets", "powerpoint-theme.xml"))
      add(zip, "ppt/theme/theme1.xml", theme)
      return unless notes

      add(zip, "ppt/theme/theme2.xml", theme)
      parts["notesMasters/notesMaster1"] = "notesMaster"
      add(zip, "ppt/notesMasters/notesMaster1.xml", page("notesMaster", note_shape(""), COLOR_MAP))
      relationships(zip, "ppt/notesMasters", "notesMaster1.xml", [["theme", "../theme/theme2.xml"]])
    end

    def self.picture(width, height, title)
      <<~XML
        <p:pic><p:nvPicPr><p:cNvPr id="2" name="Slide" descr="#{CGI.escapeHTML(title)}"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr>
        <p:blipFill><a:blip r:embed="rId2"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr>
        <a:xfrm><a:off x="0" y="0"/><a:ext cx="#{width}" cy="#{height}"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:pic>
      XML
    end

    def self.note_shape(text)
      paragraphs = text.lines(chomp: true).map { |line| line.empty? ? "<a:p/>" : "<a:p><a:r><a:t>#{CGI.escapeHTML(line)}</a:t></a:r></a:p>" }.join
      <<~XML
        <p:sp><p:nvSpPr><p:cNvPr id="2" name="Speaker Notes"/><p:cNvSpPr/><p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr>
        <p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/>#{paragraphs.empty? ? "<a:p/>" : paragraphs}</p:txBody></p:sp>
      XML
    end
    private_class_method :sections, :each_slide, :hyperlink, :link_areas, :add, :apart, :properties, :relationships, :page, :masters, :picture, :note_shape
  end
end
