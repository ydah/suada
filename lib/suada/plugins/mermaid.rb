# frozen_string_literal: true

Suada.plugin "mermaid" do |plugin|
  plugin.supports(*Suada::Plugins::STANDARD)
  plugin.fence "mermaid" do |code, ctx|
    renderer = ENV["SUADA_MERMAID_JS"]
    raise ArgumentError, "set SUADA_MERMAID_JS to an installed mermaid.min.js" unless renderer && File.file?(renderer)
    alt = code.attrs.fetch(:alt) { raise ArgumentError, "a Mermaid diagram requires alt text" }
    svg = ctx.cache("#{Digest::SHA256.file(renderer).hexdigest}\0#{code.source}") do
      require_relative "../browser_output"
      browser = Suada::BrowserOutput.launch_browser(1280, 900)
      begin
        page = browser.create_page
        page.command("Network.enable")
        page.command("Network.setBlockedURLs", urls: ["*"])
        page.command("Runtime.evaluate", expression: File.read(renderer))
        page.evaluate(<<~'JS', code.source)
          async function(source) {
            mermaid.initialize({startOnLoad:false, securityLevel:"strict", deterministicIds:true, deterministicIDSeed:"suada", htmlLabels:false, flowchart:{htmlLabels:false}});
            const {svg} = await mermaid.render("suada-diagram", source);
            document.body.innerHTML = svg;
            const root = document.querySelector("svg");
            root.setAttribute("width", Math.ceil(root.viewBox.baseVal.width));
            root.setAttribute("height", Math.ceil(root.viewBox.baseVal.height));
            for (const el of root.querySelectorAll("*")) {
              const style = getComputedStyle(el);
              for (const key of ["fill","stroke","stroke-width","stroke-dasharray","opacity","font-family","font-size","font-weight","text-anchor","dominant-baseline","marker-end","marker-start"]) {
                const val = style.getPropertyValue(key).replace(/url\(["']?(?:about:blank)?#([\w-]+)["']?\)/g, "url(#$1)");
                if (val) el.setAttribute(key, val);
              }
            }
            return root.outerHTML;
          }
        JS
      ensure
        browser.quit
      end
    end
    ctx.image(svg, alt:)
  end
end
