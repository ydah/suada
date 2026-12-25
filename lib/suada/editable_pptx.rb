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

    def self.measure(browser, index, step, &link)
      keys = step.plan.persist + step.plan.enter.map { |entry| entry.fetch(:key) }
      drawing = browser.evaluate(MEASURE, index, step.slots.keys, keys) #: drawing
      bg = %(<p:bg><p:bgPr><a:solidFill><a:srgbClr val="#{drawing.fetch("background")}"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>)
      fills = drawing.fetch("fills").each_with_index.map { |box, i| fill(box, i + 2) }
      shapes = drawing.fetch("shapes").each_with_index.map { |box, i| shape(box, i + fills.size + 2, &link) }
      [bg, (fills + shapes).join]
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

    def self.shape(box, id, &link)
      marker = box["marker"]
      if marker
        margin = (marker.fetch("indent") * 9525).round
        char = marker["char"]
        bullet = char ? %(<a:buFont typeface="Arial"/><a:buChar char="#{char}"/>) : %(<a:buAutoNum type="#{marker["scheme"]}" startAt="#{marker["start"]}"/>)
        list = %(<a:pPr marL="#{margin}" indent="-#{margin}">#{bullet}</a:pPr>)
      end
      wrap = ' wrap="none"' unless box.fetch("wrap")
      runs = box.fetch("runs").map do |run|
        props = %(sz="#{run.fetch("size").clamp(100, 400_000)}" b="#{run.fetch("bold") ? 1 : 0}" i="#{run.fetch("italic") ? 1 : 0}")
        props << ' u="sng"' if run.fetch("underline")
        props << ' strike="sngStrike"' if run.fetch("strike")
        props << %( baseline="#{run["baseline"]}") if run["baseline"]
        highlight = %(<a:highlight><a:srgbClr val="#{run.fetch("highlight")}"/></a:highlight>) if run.fetch("highlight")
        font = CGI.escapeHTML(run.fetch("font"))
        href = run["href"]
        hyperlink = link.call(href) if href
        rpr = %(<a:rPr #{props}><a:solidFill><a:srgbClr val="#{run.fetch("color")}"/></a:solidFill>#{highlight}<a:latin typeface="#{font}"/><a:ea typeface="#{font}"/><a:cs typeface="#{font}"/>#{hyperlink}</a:rPr>)
        run.fetch("text").split("\n", -1).map { |line| "<a:r>#{rpr}<a:t>#{CGI.escapeHTML(line)}</a:t></a:r>" }.join("<a:br/>")
      end
      <<~XML
        <p:sp><p:nvSpPr><p:cNvPr id="#{id}" name="#{CGI.escapeHTML(box.fetch("name"))}"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr>
        <p:spPr>#{frame(box.fetch("x"), box.fetch("y"), box.fetch("width"), box.fetch("height"))}<a:noFill/></p:spPr>
        <p:txBody><a:bodyPr#{wrap} lIns="0" rIns="0" tIns="0" bIns="0"/><a:lstStyle/><a:p>#{list}#{runs.join}</a:p></p:txBody></p:sp>
      XML
    end
    private_class_method :shape, :frame, :fill
  end
end
