# Suada architecture

Suada compiles a Markdown deck into one HTML section per step. The compiler checks the whole deck before a browser opens it. Preview, presentation, and static distribution use the same rendered deck. [Ruby entry points](lib/suada.rb)

## Compile a deck

| Stage | Output | Responsibility |
| --- | --- | --- |
| Read and parse | `Deck::Parsed` | Validate UTF-8, read frontmatter, and recognize slides and steps. Commonmarker provides the Markdown tree. The parser classifies its content into fragments and keeps source lines for diagnostics. [Source](lib/suada/source.rb) · [Parser](lib/suada/parser.rb) |
| Select and assign | `Deck::Mapped` | Read the HTML layout contracts and choose a layout per step. Assign fragments to slots and use the preceding assignment for carried slots. [Layout parser](lib/suada/layout_parser.rb) · [Mapper](lib/suada/mapper.rb) |
| Check contracts | `Deck::Checked` | Validate each slot's accepted type and item count. Report fragments that have no slot. Keep a layout selection trace for the CLI. [Checker](lib/suada/checker.rb) · [Pipeline](lib/suada/pipeline.rb) |
| Render | `Deck::Rendered` | Fill the slots, highlight code with Rouge, resolve local images, assign motion keys, and check CSS references. Keep the HTML, stylesheet, assets, and input paths for the output and watch modes. [Renderer](lib/suada/renderer.rb) · [Motion keys](lib/suada/motion/keyer.rb) · [Theme](lib/suada/theme.rb) |

The stage types preserve the order of the checks. For example, the renderer requires a checked deck. Layout mapping happens in source order so an error in an early step appears before an error in a later one.

Layout contracts and CSS selectors refer to the same assignments. A selector for a named slot or step must resolve against the selected layouts. Code highlighting and motion identity are independent. The renderer builds the highlighted code, then marks its glyphs and assigns keys for matching later steps.

## Distribute and preview

The distribution emitter stages generated files before installing them. It checks for conflicts with existing files and restores the previous generated files if installation fails. The manifest names the HTML fragment for each slide and gives its step count. The distribution contains the manifest, slide fragments, stylesheet, image assets, and viewer files. It does not emit presenter files or speaker note text. [Distribution emitter](lib/suada/emitter/distribution.rb) · [Manifest](lib/suada/manifest.rb)

The local preview server watches the compiler inputs and serves a new generation after a successful compile. It keeps the slide fragments of the last two generations in memory. When an edit fails, it keeps serving the last successful generation and reports the new diagnostic. The presenter server adds a separate notes file to its local cache. The publish check rejects private files and accidental copies of speaker notes in the distribution before it runs a deployment command. [Watcher](lib/suada/watcher.rb) · [Server](lib/suada/server.rb) · [Publisher](lib/suada/publisher.rb)

## Show a step in the browser

The viewer loads the manifest and fetches each slide fragment on demand. It inserts the requested step in a scaled Shadow DOM viewport. A slide key and step number in the URL identify the position. The motion runtime measures matching elements before and after a change and animates the difference. A request number prevents a late fragment response from replacing a newer navigation. [Viewer](lib/suada/assets/viewer.js) · [Motion runtime](lib/suada/assets/motion.js)

The presenter and audience windows share a position through a same-origin `BroadcastChannel`. PDF export and layout lint use Chrome through Ferrum. Lint measures the rendered slide, including annotations, in that browser. [Presentation shell](lib/suada/assets/shell.js) · [Browser output](lib/suada/browser_output.rb)
