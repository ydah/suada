# frozen_string_literal: true

module Suada
  module EditablePptx
    MEASURE = File.read(File.join(__dir__ || raise, "assets", "editable-pptx.js"))
    MORPH = <<~XML
      <mc:AlternateContent xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006"
        xmlns:p159="http://schemas.microsoft.com/office/powerpoint/2015/09/main">
        <mc:Choice Requires="p159"><p:transition><p159:morph option="byObject"/></p:transition></mc:Choice>
        <mc:Fallback><p:transition><p:fade/></p:transition></mc:Fallback>
      </mc:AlternateContent>
    XML

    # Without this, PowerPoint paints linked text in the theme's hyperlink color.
    LINK_COLOR = '<a:extLst><a:ext uri="{A12FA001-AC4F-418D-AE19-62706E023703}">' \
                 '<ahyp:hlinkClr xmlns:ahyp="http://schemas.microsoft.com/office/drawing/2018/hyperlinkcolor" val="tx"/></a:ext></a:extLst>'

    # Hide everything else, so that a picture has a transparent background and no text over it.
    ALONE = "html, body { background: none !important } body :not([data-suada-picture], [data-suada-picture] *) { visibility: hidden !important } " \
            "[data-suada-picture] { visibility: visible !important }"

    # Hide what the file contains as text, tables and pictures. The rest becomes the background, where it does not get in the way of editing.
    REST = "[data-suada-measured], [data-suada-measured] * { -webkit-text-fill-color: transparent !important; text-decoration-color: transparent !important; text-shadow: none !important } " \
           "[data-suada-measured] :not(.suada-code-line)::before, [data-suada-measured] ::after { -webkit-text-fill-color: currentcolor !important } " \
           "[data-suada-measured] ::marker { color: transparent !important } [data-suada-measured] :is(mark, :not(pre) > code) { background: none !important } " \
           "[data-suada-measured] :is(.suada-mark, [data-suada-table], [data-suada-table] *, [data-suada-picture]) { visibility: hidden !important }"

    def self.measure(browser, index, step, scale, decorated, still, &link)
      keys = step.plan.persist + step.plan.enter.map { |entry| entry.fetch(:key) }
      drawing = browser.evaluate(MEASURE, index, step.slots.keys, keys, still) #: drawing
      rest = [drawing.fetch("page")].select { decorated }
      paint = decorated ? %(<a:blipFill><a:blip r:embed="rId2"/><a:stretch><a:fillRect/></a:stretch></a:blipFill>) : %(<a:solidFill><a:srgbClr val="#{drawing.fetch("background")}"/></a:solidFill>)
      bg = "<p:bg><p:bgPr>#{paint}<a:effectLst/></p:bgPr></p:bg>"
      fills = drawing.fetch("fills").reject { decorated }.each_with_index.map { |box, i| fill(box, i + 2) }
      tables = drawing.fetch("tables").each_with_index.map { |box, i| table(box, i + fills.size + 2, &link) }
      pictures = drawing.fetch("pictures")
      images = pictures.each_with_index.map { |box, i| picture(box, i + fills.size + tables.size + 2, "rId#{i + rest.size + 2}", &link) }
      shapes = drawing.fetch("shapes").each_with_index.map { |box, i| shape(box, i + fills.size + tables.size + images.size + 2, &link) }
      media = capture(browser, REST, rest, scale) + capture(browser, ALONE, pictures, scale)
      [bg, (fills + tables + images + shapes).join, media] #: [String, String, Array[String]]
    ensure
      browser.evaluate(<<~JS)
        () => {
          for (const slide of document.querySelectorAll("[data-suada-measured]")) slide.removeAttribute("data-suada-measured");
          for (const picture of document.querySelectorAll("[data-suada-picture]")) picture.removeAttribute("data-suada-picture");
        }
      JS
    end

    def self.capture(browser, css, areas, scale)
      return [] if areas.empty?

      browser.command("Emulation.setDefaultBackgroundColorOverride", color: { r: 0, g: 0, b: 0, a: 0 })
      browser.evaluate("css => { const style = document.createElement('style'); style.id = 'suada-hide'; style.textContent = css; document.head.append(style) }", css)
      areas.map do |box|
        clip = { x: box.fetch("pageX"), y: box.fetch("pageY"), width: box.fetch("width"), height: box.fetch("height"), scale: }
        browser.command("Page.captureScreenshot", **(box["jpeg"] ? { format: "jpeg", quality: 90 } : { format: "png" }), clip:, captureBeyondViewport: true).fetch("data").unpack1("m0")
      end
    ensure
      browser.evaluate("() => { document.getElementById('suada-hide')?.remove() }")
      browser.command("Emulation.setDefaultBackgroundColorOverride")
    end

    def self.table(box, id, &link)
      columns = box.fetch("columns").map { |px| (px * 9525).round }
      heights = box.fetch("rows").map { |row| (row.fetch("height") * 9525).round }
      rows = box.fetch("rows").zip(heights).map { |row, height| %(<a:tr h="#{height}">#{row.fetch("cells").map { |entry| cell(entry, &link) }.join}</a:tr>) }
      <<~XML
        <p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="#{id}" name="Table #{id - 1}"/><p:cNvGraphicFramePr><a:graphicFrameLocks noGrp="1"/></p:cNvGraphicFramePr><p:nvPr/></p:nvGraphicFramePr>
        <p:xfrm><a:off x="#{(box.fetch("x") * 9525).round}" y="#{(box.fetch("y") * 9525).round}"/><a:ext cx="#{columns.sum}" cy="#{heights.sum}"/></p:xfrm>
        <a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/table"><a:tbl><a:tblPr firstRow="1"/>
        <a:tblGrid>#{columns.map { |width| %(<a:gridCol w="#{width}"/>) }.join}</a:tblGrid>#{rows.join}</a:tbl></a:graphicData></a:graphic></p:graphicFrame>
      XML
    end

    def self.cell(entry, &link)
      margins = %w[marT marR marB marL].zip(entry.fetch("padding")).map { |name, px| %(#{name}="#{((px || 0) * 9525).round}") }.join(" ")
      borders = entry.fetch("borders")
      # The schema wants this order.
      lines = { "L" => 3, "R" => 1, "T" => 0, "B" => 2 }.filter_map do |side, index|
        border = borders[index]
        next unless border

        %(<a:ln#{side} w="#{(border.fetch("width") * 9525).round}"><a:solidFill><a:srgbClr val="#{border.fetch("color")}"/></a:solidFill></a:ln#{side}>)
      end
      fill = entry["fill"]
      <<~XML
        <a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:pPr algn="#{entry.fetch("align")}">#{spacing(entry)}</a:pPr>#{text(entry.fetch("runs"), &link)}<a:endParaRPr sz="#{entry.fetch("size").clamp(100, 400_000)}"/></a:p></a:txBody>
        <a:tcPr #{margins} anchor="#{entry.fetch("anchor")}">#{lines.join}#{fill ? %(<a:solidFill><a:srgbClr val="#{fill}"/></a:solidFill>) : "<a:noFill/>"}</a:tcPr></a:tc>
      XML
    end

    def self.picture(box, id, image, &link)
      href = box["href"]
      <<~XML
        <p:pic><p:nvPicPr><p:cNvPr id="#{id}" name="#{CGI.escapeHTML(box.fetch("name"))}" descr="#{CGI.escapeHTML(box.fetch("alt"))}">#{link.call(href) if href}</p:cNvPr><p:cNvPicPr/><p:nvPr/></p:nvPicPr>
        <p:blipFill><a:blip r:embed="#{image}"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>
        <p:spPr>#{frame(box.fetch("x"), box.fetch("y"), box.fetch("width"), box.fetch("height"))}</p:spPr></p:pic>
      XML
    end

    def self.frame(*pixels, shape: "rect")
      x, y, width, height = pixels.map { |px| (px * 9525).round }
      %(<a:xfrm><a:off x="#{x}" y="#{y}"/><a:ext cx="#{width}" cy="#{height}"/></a:xfrm><a:prstGeom prst="#{shape}"><a:avLst/></a:prstGeom>)
    end

    def self.fill(box, id)
      x, y, width, height, color = box.fetch("x"), box.fetch("y"), box.fetch("width"), box.fetch("height"), box.fetch("color")
      size = width < height ? width : height
      # macOS Quick Look leaves out rectangles this thin, but it draws lines.
      if size < 2
        line = width < height ? frame(x + (size / 2.0), y, 0, height, shape: "line") : frame(x, y + (size / 2.0), width, 0, shape: "line")
        return <<~XML
          <p:cxnSp><p:nvCxnSpPr><p:cNvPr id="#{id}" name="Line #{id - 1}"/><p:cNvCxnSpPr/><p:nvPr/></p:nvCxnSpPr>
          <p:spPr>#{line}<a:ln w="#{(size * 9525).round}"><a:solidFill><a:srgbClr val="#{color}"/></a:solidFill></a:ln></p:spPr></p:cxnSp>
        XML
      end
      <<~XML
        <p:sp><p:nvSpPr><p:cNvPr id="#{id}" name="Fill #{id - 1}"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr>
        <p:spPr>#{frame(x, y, width, height)}<a:solidFill><a:srgbClr val="#{color}"/></a:solidFill><a:ln><a:noFill/></a:ln></p:spPr></p:sp>
      XML
    end

    # Quick Look puts the marker in the wrong place when a paragraph has its own indent, so the indent belongs to the level.
    def self.indents(box)
      %(marL="#{(box.fetch("margin") * 9525).round}" indent="-#{(box.fetch("marker").fetch("indent") * 9525).round}")
    end

    def self.item(box, level, &link)
      marker = box.fetch("marker")
      char = marker["char"]
      bullet = %(<a:buClr><a:srgbClr val="#{marker.fetch("color")}"/></a:buClr>)
      bullet << (char ? %(<a:buFont typeface="Arial"/><a:buChar char="#{char}"/>) : %(<a:buAutoNum type="#{marker["scheme"]}" startAt="#{marker["start"]}"/>))
      indent = " #{indents(box)}" unless indents(box) == indents(level)
      points = (box.fetch("space") * 75).round
      space = %(<a:spcBef><a:spcPts val="#{points}"/></a:spcBef>) if points.positive?
      "<a:p><a:pPr lvl=\"#{box.fetch("level")}\"#{indent}>#{spacing(box)}#{space}#{bullet}</a:pPr>#{text(box.fetch("runs"), &link)}</a:p>"
    end

    def self.shape(box, id, &link)
      hanging = ((box["hanging"] || 0) * 9525).round
      list = %( marL="#{hanging}" indent="-#{hanging}") if hanging.positive?
      wrap = ' wrap="none"' unless box.fetch("wrap")
      # PowerPoint indents the rest of a paragraph, so a wrapped line of code needs one of its own.
      paragraphs = (hanging.positive? ? lines(box.fetch("runs")) : [box.fetch("runs")]).map do |runs|
        "<a:p><a:pPr#{list}>#{spacing(box)}</a:pPr>#{text(runs, &link)}</a:p>"
      end
      items = box["paragraphs"] || [] #: Array[paragraph]
      levels = items.group_by { |entry| entry.fetch("level") }.sort.to_h.transform_values(&:first)
      style = levels.map { |level, entry| "<a:lvl#{level + 1}pPr #{indents(entry)}/>" }.join
      paragraphs = items.map { |entry| item(entry, levels.fetch(entry.fetch("level")), &link) } unless items.empty?
      <<~XML
        <p:sp><p:nvSpPr><p:cNvPr id="#{id}" name="#{CGI.escapeHTML(box.fetch("name"))}"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr>
        <p:spPr>#{frame(box.fetch("x"), box.fetch("y"), box.fetch("width"), box.fetch("height"))}<a:noFill/></p:spPr>
        <p:txBody><a:bodyPr#{wrap} lIns="0" rIns="0" tIns="0" bIns="0"/><a:lstStyle>#{style}</a:lstStyle>#{paragraphs.join}</p:txBody></p:sp>
      XML
    end

    def self.lines(runs)
      pieces = runs.flat_map { |run| run.fetch("text").lines.map { |line| run.merge("text" => line) } } #: Array[run]
      pieces.slice_after { |run| run.fetch("text").end_with?("\n") }.map do |line|
        line.map { |run| run.merge("text" => run.fetch("text").chomp) } #: Array[run]
      end
    end

    def self.spacing(box)
      leading = box["leading"]
      %(<a:lnSpc><a:spcPts val="#{(leading * 75).round}"/></a:lnSpc>) if leading
    end

    def self.text(runs, &link)
      runs.map do |run|
        props = %(sz="#{run.fetch("size").clamp(100, 400_000)}" b="#{run.fetch("bold") ? 1 : 0}" i="#{run.fetch("italic") ? 1 : 0}")
        props << ' u="sng"' if run.fetch("underline")
        props << ' strike="sngStrike"' if run.fetch("strike")
        props << %( baseline="#{run["baseline"]}") if run["baseline"]
        highlight = %(<a:highlight><a:srgbClr val="#{run.fetch("highlight")}"/></a:highlight>) if run.fetch("highlight")
        font = CGI.escapeHTML(run.fetch("font"))
        href = run["href"]
        hyperlink = link.call(href) if href
        rpr = %(<a:rPr #{props}><a:solidFill><a:srgbClr val="#{run.fetch("color")}"/></a:solidFill>#{highlight}<a:latin typeface="#{font}"/><a:ea typeface="#{font}"/><a:cs typeface="#{font}"/>#{hyperlink}</a:rPr>)
        run.fetch("text").split("\n", -1).map { |line| line.empty? ? "" : "<a:r>#{rpr}<a:t>#{CGI.escapeHTML(line)}</a:t></a:r>" }.join("<a:br/>")
      end.join
    end
    private_class_method :shape, :item, :indents, :frame, :fill, :capture, :picture, :table, :cell, :text, :lines, :spacing
  end
end
