# frozen_string_literal: true

require "cgi/escape"
require "commonmarker"
require "json"
require_relative "components"
require_relative "home"
require_relative "manual"
require "fileutils"
require "nokogiri"
require "pathname"
require "tmpdir"
require_relative "../lib/suada"
require_relative "../lib/suada/scaffold"

ROOT = Pathname(__dir__).join("..").expand_path
OUT = Pathname(ARGV.fetch(0, "_site")).expand_path
REPO = "https://github.com/ydah/suada"
GUIDES = {
  "tutorial" => "Make a deck", "motion-catalog" => "Motion", "sources" => "Sources and traces",
  "inspection" => "Inspection", "stage" => "Rehearsal", "editions" => "Editions and delivery",
  "recipes" => "Recipes", "compatibility" => "Compatibility"
}.freeze
EXAMPLES = {
  "components" => "Component examples",
  "standard-components" => "Standard components",
  "diagrams" => "Arrows and shapes",
  "structures" => "Data structures",
  "stopwatch" => "Live controls"
}.freeze
REFERENCE = {
  "syntax" => "Syntax and layouts", **EXAMPLES,
  "configuration" => "Configuration", "cli" => "Command line",
  "api" => "API", "diagnostics" => "Diagnostic codes"
}.freeze
DOCS = GUIDES.merge(REFERENCE).freeze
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

def write_page(file, title, content, section:, nav: "")
  root = section == :home ? "./" : "../"
  links = { docs: "Guides", reference: "Reference", gallery: "Examples" }.map do |slug, label|
    current = slug == section ? ' aria-current="page"' : ""
    %(<a href="#{root}#{slug}/"#{current}>#{label}</a>)
  end.join
  OUT.join(file).write(<<~HTML)
    <!doctype html>
    <html lang="en"><head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <meta name="description" content="#{title} | Suada builds Markdown presentations with HTML layouts, CSS and animated steps.">
      <title>#{title} | Suada</title>
      <link rel="icon" href="#{root}suada.svg" type="image/svg+xml">
      <link rel="stylesheet" href="#{root}landing.css">
      #{'<link rel="stylesheet" href="../examples.css">' if EXAMPLES.key?(File.basename(file, ".html"))}
      <script defer src="#{root}search.js"></script>
    </head>
    <body>
      <a class="skip" href="#main">Skip to content</a>
      <header>
        <div class="masthead">
          <a class="wordmark" href="#{root}" aria-label="Suada home"><img src="#{root}suada.svg" width="34" height="34" alt="">Suada</a>
          <nav aria-label="Project">#{links}</nav>
          <button id="search" aria-label="Search documentation" aria-haspopup="dialog" hidden>
            <svg width="18" height="18" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.8" aria-hidden="true"><circle cx="8.5" cy="8.5" r="6"/><path d="M13 13l5 5"/></svg>
            <span>Search docs</span><kbd>/</kbd>
          </button>
          <a class="github" href="#{REPO}">GitHub <span aria-hidden="true">↗</span></a>
        </div>
      </header>
      <main id="main" class="#{nav.empty? ? section : 'documents'}">#{nav}#{content}</main>
      <footer><span>Suada #{Suada::VERSION}</span><a href="#{REPO}/blob/main/CONTRIBUTING.md">Contribute</a><a href="#{REPO}/blob/main/LICENSE.txt">MIT license</a></footer>
      <dialog aria-label="Search documentation">
        <form method="dialog"><input type="search" autofocus placeholder="Search documentation" aria-label="Search documentation"><button>Close</button></form>
        <div id="results" aria-live="polite"></div>
      </dialog>
    </body></html>
  HTML
end

def navigation(name)
  groups = { "Guides" => GUIDES, "Reference" => REFERENCE }.map do |title, pages|
    links = pages.map do |slug, label|
      current = slug == name ? ' aria-current="page"' : ""
      %(<a href="#{slug}.html"#{current}>#{label}</a>)
    end.join
    "<strong>#{title}</strong>#{links}"
  end.join
  %(<details class="chapters" open><summary>Browse documentation</summary><nav class="doc-nav" aria-label="Documentation">#{groups}</nav></details>)
end

def contents(fragment, path = "")
  fragment.css("h2").map do |h|
    %(<a href="#{path}##{h['id']}">#{CGI.escapeHTML(h.text)}</a>)
  end.join
end

def diagnostics
  rows = Suada::Diagnostics::EXPLANATIONS.sort.map do |code, explanation|
    %(<tr id="#{code}"><th scope="row"><a href="##{code}">#{code}</a></th><td>#{CGI.escapeHTML(explanation)}</td></tr>)
  end.join
  Nokogiri::HTML5.fragment(<<~HTML)
    <h1 id="diagnostic-codes">Diagnostic codes</h1>
    <p>Run <code>suada explain SU0402</code> with the code from your report to see the explanation for your installed version.
    See <a href="syntax.html#diagnostics">diagnostic formats and exit statuses</a>.</p>
    <table><thead><tr><th>Code</th><th>Cause and suggested fix</th></tr></thead><tbody>#{rows}</tbody></table>
  HTML
end

def search_entries(name, title, fragment)
  entries = []
  fragment.element_children.each do |node|
    if %w[h1 h2 h3].include?(node.name)
      entries << { page: title, title: node.text, url: "docs/#{name}.html##{node['id']}", text: +"" }
    elsif name == "diagnostics" && node.name == "table"
      node.css("tr[id]").each do |row|
        entries << { page: title, title: row["id"], url: "docs/#{name}.html##{row['id']}", text: row.at_css("td").text }
      end
    else
      entries.last[:text] << " " << node.text.strip
    end
  end
  entries
end

def reference_index(chapters)
  sections = chapters.map do |slug, chapter|
    href = "../docs/#{slug}.html"
    links = contents(chapter, href)
    links = "<p>Look up a diagnostic code and find a suggested fix.</p>" if slug == "diagnostics"
    %(<section><h2><a href="#{href}">#{REFERENCE.fetch(slug)}</a></h2><div>#{links}</div></section>)
  end.join
  <<~HTML
    <h1>Reference manual</h1>
    <p>Suada #{Suada::VERSION} (main) · <a href="manual.html">Read or print on one page</a> ·
      <a href="manual.html" download="suada-reference-#{Suada::VERSION}.html">Download HTML</a></p>
    <p>This manual follows <a href="#{REPO}">main</a>. The <a href="https://rubygems.org/gems/suada">released gem</a> may differ.
    Check your installation with <code>suada version</code>.</p>
    <p>To match the examples, save the <a href="slides.css" download="slides.css">demo stylesheet</a> as
    <code>css/slides.css</code> beside your Markdown file in an empty project.</p>
    #{sections}
  HTML
end

def render_markdown(file)
  options = { render: { hardbreaks: true, github_pre_lang: true }, extension: { header_ids: "", table: true, autolink: true, strikethrough: true, tasklist: true } }
  html = Commonmarker.to_html(file.read, options:, plugins: { syntax_highlighter: nil })
  fragment = Nokogiri::HTML5.fragment(html)
  fragment.css("a[href]").each do |link|
    href, anchor = link["href"].split("#", 2)
    next if href.nil? || href.empty? || href.match?(/\A(?:\/|[a-z][\w+.-]*:)/i)

    target = file.dirname.join(href).cleanpath.relative_path_from(ROOT).to_s
    name = File.basename(target, ".md")
    url = target == "docs/#{name}.md" && DOCS.key?(name) ? "#{name}.html" : "#{REPO}/blob/main/#{target}"
    link["href"] = anchor ? "#{url}##{anchor}" : url
  end
  fragment
end

def examples(entries)
  entries.map do |slug, (title, summary, source)|
    link = source ? %(<a href="#{REPO}/blob/main/#{source}">Source</a>) : ""
    %(<li><a class="example-title" href="#{slug}/">#{title}</a><p>#{summary}</p>#{link}</li>)
  end.join("\n")
end

Suada.build(ROOT.join("site/eclipse/deck.md").to_s, out: OUT.to_s)
FileUtils.cp_r(ROOT.join("site/public/.").to_s, OUT)
FileUtils.cp(ROOT.join("llms.txt"), OUT)
FileUtils.cp(ROOT.join("docs/images/suada.svg"), OUT)
FileUtils.mkdir_p(%w[docs gallery reference].map { |name| OUT.join(name) })
OUT.join("reference/slides.css").write(ROOT.join("lib/suada/defaults/css/base.css").read + "\n" + ROOT.join("site/preview-slide.css").read)
write_page("index.html", "Slides in Markdown", home, section: :home)

search = []
pages = DOCS.to_h do |name, title|
  fragment = name == "diagnostics" ? diagnostics : render_markdown(ROOT.join("docs/#{name}.md"))
  search.concat(search_entries(name, title, fragment))
  embed_components(fragment, name) if EXAMPLES.key?(name)
  toc = contents(fragment)
  sidebar = %(<nav class="toc" aria-label="On this page"><strong>On this page</strong>#{toc}</nav>) unless toc.empty?
  content = %(<article id="article">#{fragment.to_html}</article>#{sidebar})
  section = GUIDES.key?(name) ? :docs : :reference
  write_page("docs/#{name}.html", title, content, section:, nav: navigation(name))
  [name, fragment]
end
FileUtils.cp(OUT.join("docs/tutorial.html"), OUT.join("docs/index.html"))
OUT.join("search.json").write(JSON.generate(search))
chapters = pages.slice(*REFERENCE.keys)
write_page("reference/index.html", "Reference manual", reference_index(chapters), section: :reference)
write_manual(OUT.join("reference/manual.html"), chapters)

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
write_page("gallery/index.html", "Examples", <<~HTML, section: :gallery)
  <h1>Examples</h1>
  <p>Open a deck and use the arrow keys to move through its steps.</p>
  <h2>Decks</h2><ul class="examples">#{examples(DECKS)}</ul>
  <h2>Bundled themes</h2><ul class="examples">#{examples(THEMES)}</ul>
HTML
