<h1 align="center">
  <a href="https://ydah.github.io/suada/"><img src="docs/images/suada.svg" width="58" alt=""><br>Suada</a>
</h1>

<p align="center"><strong>Write slides in Markdown, shape them with HTML and CSS, and reveal them one step at a time.</strong></p>

<p align="center">
  <a href="https://rubygems.org/gems/suada"><img src="https://img.shields.io/gem/v/suada?style=flat-square&amp;label=gem&amp;color=319e8c&amp;logo=rubygems&amp;logoColor=white" alt="RubyGems version"></a>
  <a href="https://rubygems.org/gems/suada"><img src="https://img.shields.io/gem/dt/suada?style=flat-square&amp;label=downloads&amp;color=4d69af" alt="Total RubyGems downloads"></a>
  <a href="suada.gemspec"><img src="https://img.shields.io/badge/Ruby-3.4%2B-cc342d?style=flat-square&amp;logo=ruby&amp;logoColor=white" alt="Ruby &gt;= 3.4"></a>
  <a href="https://github.com/ydah/suada/actions/workflows/main.yml"><img src="https://img.shields.io/github/actions/workflow/status/ydah/suada/main.yml?style=flat-square&amp;branch=main&amp;label=CI" alt="CI status"></a>
  <a href="LICENSE.txt"><img src="https://img.shields.io/badge/license-MIT-356aa0?style=flat-square" alt="MIT license"></a>
</p>

<p align="center">
  <a href="https://github.com/ydah/suada/actions/workflows/codeql.yml"><img src="https://img.shields.io/github/actions/workflow/status/ydah/suada/codeql.yml?style=flat-square&amp;branch=main&amp;label=CodeQL" alt="CodeQL status"></a>
  <a href="https://ydah.github.io/suada/reference/"><img src="https://img.shields.io/badge/documentation-reference-317a66?style=flat-square" alt="Documentation"></a>
  <a href="https://github.com/ydah/suada/issues"><img src="https://img.shields.io/github/issues/ydah/suada?style=flat-square&amp;label=issues" alt="Open issues"></a>
</p>

<p align="center">
  <a href="https://ydah.github.io/suada/">Try the live demo</a> ·
  <a href="#start-a-talk">Quick start</a> ·
  <a href="https://ydah.github.io/suada/docs/">Guides</a> ·
  <a href="https://ydah.github.io/suada/reference/">Reference manual</a> ·
  <a href="https://ydah.github.io/suada/gallery/">Examples</a>
</p>

## Start a talk

With Ruby 3.4 or later installed, run these commands to open your first deck in the browser.

```sh
gem install suada
suada new talk
cd talk
suada preview
```

Edit `deck.md` and save to see your changes. Use the arrow keys to advance. Suada checks each slide against its HTML layout and points to the source line when something doesn't fit.

## Build a technical talk

Try the [Japanese parser walkthrough](docs/editions.md). Generate steps from a trace, follow a Ruby excerpt through edits, rehearse a shorter route and share a searchable public edition. Keep the stage and public outputs separate. A skipped slide still ships unless you exclude it from the selected edition.

- [Source excerpts, traces and translations](docs/sources.md)
- [Projection, layout and motion checks](docs/inspection.md)
- [Rehearsal, presenter controls and recovery](docs/stage.md)
- [Reader, handouts, video and distribution](docs/editions.md#inspect-and-hand-off-a-public-build)

## Write slides

<a name="show-a-slide-in-steps"></a>

The [eclipse demo](https://ydah.github.io/suada/) uses one slide with three steps. Here are the first two steps of its [Markdown source](site/eclipse/deck.md).

```markdown
<!-- {"key":"eclipse"} -->
# Solar eclipse

The Moon moves in front of the Sun.

+++ {carry}

The Moon covers the Sun.
```

| In your Markdown | What it does |
| --- | --- |
| `---` on its own line, with blank lines around it | Starts a new slide. |
| `+++` on its own line | Starts a new step within the slide. |
| `+++ {carry}` | Keeps the previous step's slots unless you replace their content. |
| `<!-- {"key":"eclipse"} -->` | Gives the slide a stable URL. Link directly to step two with `#eclipse/2`. |
| `<!-- Pause for questions. -->` | Adds a private speaker note for the whole slide. |

The demo's [HTML layout](site/eclipse/layouts/eclipse.html) names the Sun and Moon. Its [CSS](site/eclipse/css/eclipse.css) positions the Moon at each step, and Suada animates the move.

Use explicit keys to animate text and code between steps. See the [syntax reference](docs/syntax.md) and the [motion catalog](docs/motion-catalog.md).

See the [presentation recipes](docs/recipes.md) for preflight, remote control, offline decks and exports. Browse the [API reference](docs/api.md) for manifests, browser control and plugins.

## Check a layout

Run `suada layouts site/eclipse/deck.md --explain eclipse/2` from this repository to see how Suada selects a layout for the second step. Layouts declare which content types fit each slot and how many items the slot accepts. See the [slot contracts](docs/syntax.md#layout-contracts).

## Present and distribute

| Command | Result |
| --- | --- |
| `suada preview` | Open a live preview on localhost. Add `--no-open` to print the URL without opening a browser. |
| `suada present` | Open the presenter view with notes, section timing, and an audience window synchronized on this browser. |
| `suada present --remote` | Show separate controller and audience links and QR codes for devices on the same LAN. |
| `suada build` | Write a static deck to `dist/`. Use `-o DIR` to choose a directory or `--watch` to rebuild on edits. |
| `suada export pdf -o talk.pdf` | Print the last step of each slide with PDF tags and bookmarks. Use `--steps all` for every step or `--notes` for speaker-note pages. |
| `suada export png --steps all -o images/` | Save canvas-sized images. Use `webp` for WebP, or omit `--steps all` for final steps only. |
| `suada export pptx --editable -o talk.pptx` | Experimental editable text boxes with PowerPoint Morph on morph steps. |
| `suada export pptx --notes -o talk.pptx` | Place each step on a PowerPoint slide as an image. Use `--steps last` for one slide per source slide. |
| `suada export handout -o handout.html` | Write final-step thumbnails and text. Choose an `.html` or `.pdf` file and add `--notes` to include speaker notes. |
| `suada lint` | Find slots, markers, and callouts that overflow a slide. |
| `suada publish -- COMMAND [ARG...]` | Check the distribution for private notes and presenter files, then run your deployment command. |

In the presenter window, press **B** for blackout, type a slide number and press **Enter** to jump, or press **?** for keyboard shortcuts. Select **Laser** or **Draw** and point at the current slide. **Clear ink** erases the marks. Navigation clears them on both screens. Use **A−** and **A+** to change the notes size. The agenda shows how far each section is under or over its planned time.

Remote mode listens on the network using HTTP. Use a trusted LAN and keep the controller link and QR code private. Controllers can read notes, change slides, and end the session. Share the viewer link with the audience. Viewers follow the current slide, step, blackout, and annotations, including after reconnecting. Ending the presentation invalidates both links.

Editable PPTX places text from slide slots and keyed layout labels at positions measured by Chrome. It preserves a solid slide background, font family, size, text color, bold, italic and underline. PowerPoint matches text boxes named `!!key` during Morph. Installed fonts and line wrapping can change their appearance. Images, media, equations, list markers, table borders, CSS backgrounds on elements, gradients, transformations, decorations, per-glyph motion and other browser animations are omitted. The default image-based PowerPoint export preserves these visuals as still images.

Serve `dist/` over HTTP. Document exports include private speaker notes only when you pass `--notes`. Export and lint require Chrome or Chromium and the `ferrum` gem. PowerPoint export also requires `rubyzip` (`gem install rubyzip` or add it to your Gemfile). Install it with `gem install ferrum`, or add it to your Gemfile when using Bundler.

Build errors go to standard error. Use `--format json` to read their stable diagnostic codes in scripts. See [diagnostics](docs/syntax.md#diagnostics).

## Ruby API

```ruby
require "suada"

deck = Suada.compile("deck.md")
puts deck.slides.first.html

result = Suada.build("deck.md", out: "dist")
puts result.slide_count
```

Use `slide.steps` for individual rendered states. Both `slide.html` and the distributed slide file contain one section per step. Manifest version 2 records each slide's step count and entrance transition.

## Development

See [contributing](CONTRIBUTING.md) for local checks and [architecture](ARCHITECTURE.md) for the compiler and browser runtime.

## Editor and agent tooling

### VS Code

Open the extension from this checkout with `suada` on your `PATH`. Install its dependencies and launch an extension development window.

```sh
npm ci --prefix editors/vscode
code --extensionDevelopmentPath="$PWD/editors/vscode" /path/to/deck-folder
```

Open `deck.md` or a `*.suada.md` file for diagnostics, completion, definitions and rename. Run **Suada: Open Slide Preview** to follow your cursor in a preview beside the editor. Alt-click a slot in the preview to jump to its Markdown source.

### MCP for deck authoring

Configure a stdio MCP client to launch `suada mcp --root /absolute/path/to/decks`. The root defaults to the working directory. If using Bundler, launch `bundle exec suada mcp --root /absolute/path/to/decks` in the project bundle.

Use `syntax` for the installed syntax reference. Pass a workspace-relative Markdown `path` to `check` for JSON diagnostics or `layouts` for slot contracts. Both `explain` and `render_step` take the same `path`, a slide `key`, and a one-based `step`. The former returns the layout dispatch trace. The latter uses Ferrum and Chrome to return a PNG from local assets. The server writes protocol messages to stdout and exits when stdin closes. It supports the [2025-11-25 MCP stdio protocol](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports).

See the [agent guide](llms.txt) and [generation evaluation](eval/README.md) for a reproducible generate, check and repair loop.

[MIT license](LICENSE.txt)
