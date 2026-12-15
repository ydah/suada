# frozen_string_literal: true

def manual_href(href, chapter, chapters)
  return "##{chapter}-#{href.delete_prefix("#")}" if href.start_with?("#")

  match = %r{\A(?:\./)?([a-z0-9-]+)\.(?:md|html)(?:#(.+))?\z}.match(href)
  if match
    _, slug, anchor = match.to_a
    return "##{[slug, anchor].compact.join("-")}" if chapters.key?(slug)

    return "https://ydah.github.io/suada/docs/#{slug}.html#{"##{anchor}" if anchor}"
  end
  return "https://github.com/ydah/suada/blob/main/#{href.delete_prefix("../")}" if href.start_with?("../")

  href
end

def write_manual(path, chapters)
  contents = []
  articles = chapters.map do |slug, source|
    chapter = source.dup
    chapter.css("iframe").each { |frame| frame.remove_attribute("loading") }
    chapter.css("[id]").each { |node| node["id"] = "#{slug}-#{node["id"]}" }
    chapter.css("a[href]").each { |link| link["href"] = manual_href(link["href"], slug, chapters) }
    title = CGI.escapeHTML(chapter.at_css("h1").text)
    sections = chapter.css("h2[id]").map do |heading|
      %(<li><a href="##{CGI.escapeHTML(heading["id"])}">#{CGI.escapeHTML(heading.text)}</a></li>)
    end
    contents << %(<li><a href="##{slug}">#{title}</a><ul>#{sections.join}</ul></li>)
    chapter.css("h1,h2,h3,h4,h5").each { |node| node.name = "h#{node.name[1].to_i + 1}" }
    %(<article id="#{slug}">#{chapter.to_html}<a class="back" href="#contents">Back to contents</a></article>)
  end

  path.write(<<~HTML)
    <!doctype html>
    <html lang="en"><head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <link rel="icon" href="data:image/svg+xml;base64,#{[ROOT.join("docs/images/suada.svg").binread].pack("m0")}">
    <title>Suada reference manual · #{Suada::VERSION}</title>
    <style>
      body { margin:auto; max-width:52rem; padding:clamp(1rem,5vw,4rem); color:#121934; background:white;
        font:1rem/1.6 system-ui,sans-serif; overflow-wrap:anywhere }
      a { color:#243fc0; text-underline-offset:.18em }
      :focus-visible { outline:2px solid #243fc0; outline-offset:3px }
      [id] { scroll-margin-block-start:1rem }
      h1,h2,h3,h4 { line-height:1.2; margin:1.7em 0 .6em; break-after:avoid }
      h1 { margin-top:0; font-size:clamp(2rem,5vw,3.25rem); letter-spacing:-.04em }
      h2 { font-size:2em; border-top:2px solid #243fc0; padding-top:.55em }
      h3 { font-size:1.4em }
      header p,nav ol>li>a,.back { font-weight:650 }
      nav ol { columns:2 18rem; column-gap:3rem; padding-left:1.6em }
      nav ol>li { break-inside:avoid; padding-bottom:1em }
      nav ul { list-style:none; padding:0; font-size:.92em }
      .anchor { display:none }
      code { font: .92em ui-monospace,monospace }
      pre { white-space:pre-wrap; border-left:3px solid #243fc0; padding:.8em 1em; background:#f3f5ff; line-height:1.4 }
      table { border-collapse:collapse; font-size:.92em; line-height:1.45; width:100% }
      td,th { padding:.5em; border-bottom:1px solid #ccd1e0; text-align:left; vertical-align:top }
      th { border-bottom-color:#121934 }
      tbody th { white-space:nowrap }
      article:has(iframe) { container-type:inline-size }
      .example-preview { display:block; border:0; width:100%; height:56.25cqw; break-inside:avoid }
      .with-controls { height:calc(56.25cqw + 48px) }
      @page { margin:17mm }
      @media print {
        body { padding:0; max-width:none; font-size:10pt; line-height:1.4 }
        article { break-before:page }
        .with-controls { height:56.25cqw }
        article h2 { margin-top:0 }
        tr,pre { break-inside:avoid }
        a { color:inherit }
        nav a { text-decoration:none }
        .back { display:none }
        p { orphans:3; widows:3 }
      }
    </style>
    </head><body>
    <header><p>Suada #{Suada::VERSION} · main</p><h1>Suada reference manual</h1></header>
    <nav id="contents" aria-label="Contents"><h2>Contents</h2><ol>#{contents.join}</ol></nav>
    <main>#{articles.join("\n")}</main>
    </body></html>
  HTML
end
