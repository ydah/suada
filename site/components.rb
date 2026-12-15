# frozen_string_literal: true

require "rouge"

# Build each example in isolation so it can't rely on another example's files.
def component_preview(title, blocks)
  Dir.mktmpdir("suada-example") do |dir|
    root = Pathname(dir)
    styles = root.join("css")
    styles.mkpath
    # A local CSS directory replaces Suada's default stylesheet.
    FileUtils.cp(ROOT.join("lib/suada/defaults/css/base.css"), styles)
    FileUtils.cp(ROOT.join("site/preview-slide.css"), styles.join("zz-preview.css"))
    %w[tile.svg tone.wav sample.webm].each { |name| FileUtils.cp(ROOT.join("spec/fixtures/decks/content", name), root) }
    blocks.each do |block|
      case block["lang"]
      when "markdown"
        root.join("deck.md").write(block.text)
      when "css"
        styles.join("clip.css").write(block.text)
      when "html"
        name = Nokogiri::HTML5.fragment(block.text).at_css("template")&.[]("data-component")
        raise "Invalid component name in #{title}" if name && !Suada::Attributes::KEY.match?(name)

        file = root.join(name ? "components/#{name}.html" : "layouts/example.html")
        file.dirname.mkpath
        file.write(block.text)
      end
    end
    deck = Suada.compile(root.join("deck.md").to_s)
    raise "#{title} must contain a single slide" unless deck.slides.one?

    path = root.join("example.html")
    Suada::Emitter::Static.single_file(deck, path.to_s)
    viewer = Nokogiri::HTML5(path.read)
    toolbar = Nokogiri::HTML5.fragment(File.read(File.join(__dir__, "preview.html")))
    toolbar.css("[data-to], #step").remove if deck.slides.first.steps.one?
    viewer.at_css("head").add_child(toolbar.at_css("style"))
    viewer.at_css("nav").replace(toolbar)
    viewer.to_html
  end
end

def example_window(heading, blocks, chapter)
  group = "example-#{chapter}-#{heading['id']}"
  window = Nokogiri::HTML5.fragment(<<~HTML).at_css(".example-window")
    <div class="example-window">
      <div class="example-switch" role="radiogroup" aria-label="#{CGI.escapeHTML(heading.text)} view">
        <label class="show-preview"><input type="radio" name="#{group}" checked>
          <svg viewBox="0 0 24 24" aria-hidden="true"><rect x="2" y="4" width="20" height="14" rx="2"/><path d="M12 18v3M8 21h8"/></svg>Preview</label>
        <label class="show-code"><input type="radio" name="#{group}">
          <svg viewBox="0 0 24 24" aria-hidden="true"><path d="m7 6-6 6 6 6m10-12 6 6-6 6M14 3l-4 18"/></svg>Code</label>
      </div>
      <iframe class="example-preview" loading="lazy"></iframe>
    </div>
  HTML
  frame = window.at_css("iframe")
  frame["title"] = heading.text
  frame["srcdoc"] = component_preview(heading.text, blocks)
  source = blocks.last
  code = source.at_css("code")
  code.inner_html = Rouge::Formatters::HTML.new.format(Rouge::Lexers::Markdown.new.lex(code.text))
  frame.add_previous_sibling(source.dup)
  source.replace(window)
end

def embed_components(fragment, chapter)
  fragment.css("h2").each do |heading|
    blocks = heading.xpath("following-sibling::*").take_while { |node| node.name != "h2" }.select { |node| node.name == "pre" }
    unless blocks.last&.[]("lang") == "markdown" && blocks[0...-1].all? { |node| %w[html css].include?(node["lang"]) }
      raise "Expected optional HTML or CSS followed by one Markdown example in #{heading.text}"
    end

    example_window(heading, blocks, chapter)
  end
end
