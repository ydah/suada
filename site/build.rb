# frozen_string_literal: true

require "commonmarker"
require "fileutils"
require "nokogiri"
require "pathname"
require "tmpdir"
require_relative "../lib/suada"
require_relative "../lib/suada/scaffold"

ROOT = Pathname(__dir__).join("..").expand_path
OUT = Pathname(ARGV.fetch(0, "_site")).expand_path
DOCS = {
  "tutorial" => "Tutorial", "syntax" => "Syntax and layouts", "motion-catalog" => "Motion",
  "sources" => "Sources and traces", "inspection" => "Inspection", "stage" => "Rehearsal",
  "editions" => "Editions and delivery", "recipes" => "Recipes", "cli" => "Command line",
  "configuration" => "Configuration", "api" => "API", "compatibility" => "Compatibility"
}.freeze
THEMES = {
  "light" => ["Light", "A light canvas for everyday decks."],
  "dark" => ["Dark", "A dark canvas with light syntax highlighting."],
  "talk" => ["Talk", "Larger type for rooms and projectors."]
}.freeze
DECKS = {
  "eclipse" => ["Eclipse", "Trace a solar eclipse through animated steps.", "site/eclipse/deck.md"],
  "motion" => ["Motion catalog", "Follow moving text, code and callouts.", "spec/fixtures/decks/motion/deck.md"],
  "motion-v2" => ["Text and code motion", "Try staggered entries, code focus and grapheme motion.", "spec/fixtures/decks/motion-v2/deck.md"],
  "math" => ["Binomial expansion", "Watch an equation rearrange its terms.", "spec/fixtures/decks/math/deck.md"],
  "content" => ["Local media and footnotes", "Open citations and play audio or video.", "spec/fixtures/decks/content/deck.md"]
}.freeze

def write_page(path, title, content, nav: "")
  path.write(<<~HTML)
    <!doctype html>
    <html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
    <title>#{title} | Suada</title><link rel="stylesheet" href="../landing.css"></head>
    <body class="documents">
      <header class="masthead">
        <a class="wordmark" href="../" aria-label="Suada home"><span class="deck-mark" aria-hidden="true"></span>Suada</a>
        <nav aria-label="Project"><a href="../docs/">Docs</a><a href="../gallery/">Gallery</a></nav>
      </header>
      <main>#{nav}<article id="article">#{content}</article></main>
    </body></html>
  HTML
end

def render_markdown(file)
  options = { extension: { header_ids: "" } }
  html = Commonmarker.to_html(file.read, options:, plugins: { syntax_highlighter: nil })
  fragment = Nokogiri::HTML5.fragment(html)
  fragment.css("a[href]").each do |link|
    href, anchor = link["href"].split("#", 2)
    next if href.nil? || href.empty? || href.match?(/\A(?:\/|[a-z][\w+.-]*:)/i)

    target = file.dirname.join(href).cleanpath.relative_path_from(ROOT).to_s
    name = File.basename(target, ".md")
    url = target == "docs/#{name}.md" && DOCS.key?(name) ? "#{name}.html" : "https://github.com/ydah/suada/blob/main/#{target}"
    link["href"] = anchor ? "#{url}##{anchor}" : url
  end
  fragment.to_html
end

def examples(entries)
  entries.map do |slug, (title, summary, source)|
    link = source ? %(<a href="https://github.com/ydah/suada/blob/main/#{source}">Source</a>) : ""
    %(<li><a class="example-title" href="#{slug}/">#{title}</a><p>#{summary}</p>#{link}</li>)
  end.join("\n")
end

Suada.build(ROOT.join("site/eclipse/deck.md").to_s, out: OUT.to_s)
FileUtils.cp_r(ROOT.join("site/public/.").to_s, OUT)
FileUtils.cp(ROOT.join("llms.txt"), OUT)
FileUtils.mkdir_p([OUT.join("docs"), OUT.join("gallery")])

DOCS.each do |name, title|
  links = DOCS.map do |slug, label|
    current = slug == name ? ' aria-current="page"' : ""
    %(<a href="#{slug}.html"#{current}>#{label}</a>)
  end.join
  nav = %(<nav class="doc-nav" aria-label="Documentation">#{links}</nav>)
  html = render_markdown(ROOT.join("docs/#{name}.md"))
  write_page(OUT.join("docs/#{name}.html"), title, html, nav:)
  write_page(OUT.join("docs/index.html"), title, html, nav:) if name == "tutorial"
end

OUT.join("docs/e2e-checklist.html").write(<<~HTML)
  <!doctype html><html lang="en"><meta charset="utf-8"><title>Venue checklist</title>
  <meta http-equiv="refresh" content="0;url=stage.html#check-the-venue">
  <a href="stage.html#check-the-venue">Venue checklist</a></html>
HTML

Dir.mktmpdir("suada-themes") do |dir|
  THEMES.each_key do |theme|
    deck = File.join(dir, theme)
    Suada::Scaffold.create(deck, theme: theme)
    Suada.build(File.join(deck, "deck.md"), out: OUT.join("gallery/#{theme}").to_s)
  end
end
DECKS.each do |name, (_title, _summary, source)|
  Suada.build(ROOT.join(source).to_s, out: OUT.join("gallery/#{name}").to_s)
end
write_page(OUT.join("gallery/index.html"), "Gallery", <<~HTML)
  <h1>Gallery</h1>
  <h2>Decks</h2><ul class="examples">#{examples(DECKS)}</ul>
  <h2>Bundled themes</h2><ul class="examples">#{examples(THEMES)}</ul>
HTML
