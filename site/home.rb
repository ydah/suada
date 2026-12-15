# frozen_string_literal: true

def home
  lines = ROOT.join("site/eclipse/deck.md").read.split(/\n\n(?=\+\+\+)/)
  source = lines.map.with_index(1) do |step, number|
    text = CGI.escapeHTML(step.strip).gsub(/^(# .+|\+\+\+ \{carry\})$/, '<b>\1</b>')
    %(<span data-step="#{number}">#{text}</span>)
  end.join("\n\n")
  <<~HTML
    <div class="intro">
      <h1>Slides in Markdown.</h1>
      <p>Write your talk in plain text. Style it with HTML and CSS. <br>Reveal each step as you present.</p>
      <div class="actions">
        <a class="guide" href="./docs/">Get started <span aria-hidden="true">→</span></a>
        <a href="./reference/">Reference manual</a>
      </div>
    </div>
    <figure aria-label="Interactive example presentation">
      <div class="source">
        <a href="#{REPO}/blob/main/site/eclipse/deck.md">eclipse.md <span aria-hidden="true">↗</span></a>
        <pre><code>#{source}</code></pre>
      </div>
      <div class="preview">
        <div id="stage"><a href="./gallery/eclipse/">Open the eclipse example</a></div>
        <div class="controls" hidden>
          <button type="button" id="prev" aria-label="Previous step" disabled>←</button>
          <output aria-live="polite"></output>
          <button type="button" id="next" aria-label="Next step">→</button>
        </div>
      </div>
    </figure>
    <div class="start">
      <section>
        <h2>Quick start</h2>
        <p>Install the latest release with Ruby 3.4 or later.</p>
        <pre><code>gem install suada
    suada new talk
    cd talk
    suada preview</code></pre>
        <p>Edit <code>deck.md</code> and save to update the preview.</p>
      </section>
      <section>
        <h2>Guides</h2>
        <a href="./docs/">Make your first deck</a>
        <a href="./docs/syntax.html#layout-contracts">Create a custom layout</a>
        <a href="./docs/sources.html">Include code from a source file</a>
        <a href="./docs/stage.html">Rehearse and present</a>
        <a href="./docs/recipes.html#export-for-sharing-or-printing">Export and share a talk</a>
      </section>
    </div>
    <script type="module" src="./landing.js"></script>
  HTML
end
