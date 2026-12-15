# frozen_string_literal: true

# Build each example in isolation so it can't rely on another example's files.
def component_preview(title, blocks)
  Dir.mktmpdir("suada-example") do |dir|
    root = Pathname(dir)
    %w[tile.svg tone.wav sample.webm].each { |name| FileUtils.cp(ROOT.join("spec/fixtures/decks/content", name), root) }
    blocks.each do |block|
      case block["lang"]
      when "markdown"
        root.join("deck.md").write(block.text)
      when "css"
        root.join("css").mkpath
        root.join("css/clip.css").write(block.text)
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
    # Reserve a control strip below the canvas so the viewer never covers the example.
    controls = deck.slides.first.steps.length > 1
    css = controls ? "#stage{bottom:48px}nav{inset:auto 0 0;justify-content:center;height:48px}" : "nav{display:none}"
    html = path.read.sub("</style>", "#{css} @media print{nav{display:none}#stage{bottom:0}}</style>")
    [html, controls]
  end
end

def embed_components(fragment)
  fragment.css("h2").each do |heading|
    blocks = heading.xpath("following-sibling::*").take_while { |node| node.name != "h2" }.select { |node| node.name == "pre" }
    unless blocks.last&.[]("lang") == "markdown" && blocks[0...-1].all? { |node| %w[html css].include?(node["lang"]) }
      raise "Expected optional HTML or CSS followed by one Markdown example in #{heading.text}"
    end

    frame = Nokogiri::XML::Node.new("iframe", fragment.document)
    frame["title"] = heading.text
    html, controls = component_preview(heading.text, blocks)
    frame["class"] = controls ? "example-preview with-controls" : "example-preview"
    frame["srcdoc"] = html
    frame["loading"] = "lazy"
    blocks.last.add_next_sibling(frame)
  end
end
