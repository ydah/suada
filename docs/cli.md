# Command line

Run `suada help` for the installed command list. In a Bundler project, prefix commands with `bundle exec`. The examples that use editions assume the [parser talk](editions.md) with `stage` and `web` defined in `suada.yml`.

`[DECK]` is an optional path to a UTF-8 Markdown file. It defaults to `deck.md` in the working directory. A directory selects the `deck.md` inside it. Brackets denote optional arguments. Replace uppercase words with values. Input and output arguments are file or directory paths. Only the protocol servers read requests from stdin. A delegated publish command inherits the terminal streams.

| Shared option | Applies to | Effect |
| --- | --- | --- |
| `--edition NAME` | `build`, `check`, `layouts`, `preview`, `present`, `rehearse`, `export`, `lint`, `preflight`, `publish`, `model`, `snippets`, `plugin-test` | Compile the named edition. Without it, compilation includes all non-draft slides, even skipped slides. |
| `--format FORMAT` | The edition commands above except `preview`, plus `trace`, `translations`, `migrate` | Choose `human` (default), `json`, `sarif` or `github` for diagnostics on stderr. |
| `-o PATH`, `--out PATH`, `--output PATH` | `build`, `trace`, `export` | Set the output path relative to the working directory or use an absolute path. |
| `--port N`, `--no-open` | `preview`, `present`, `rehearse` | Select port 0–65535. The default 0 selects an available port. The server prints its URL and opens the browser unless you pass `--no-open`. |
| `--no-color` | All commands | Disable diagnostic colors. Setting `NO_COLOR` has the same effect. |

Results and status messages go to stdout. Diagnostics and usage errors go to stderr. To save a diagnostic report, use `suada check --format json 2> diagnostics.json`. The `check`, `lint` and `preflight` commands emit JSON and SARIF even for an empty result.

Exit status **0** means success or a keyboard interrupt handled by the CLI. **1** indicates a build error, failed check or difference described below. **2** indicates invalid usage or a missing prerequisite reported as a usage error. **3** indicates an unexpected internal error. `publish` returns the delegated command's status once it runs.

## suada new

`suada new NAME [--theme THEME]`

Create a new directory containing `deck.md`, layouts, CSS and a `.gitignore`. Choose `light` (default), `dark` or `talk`. The directory must not already exist.

```sh
suada new my-talk --theme dark
cd my-talk
```

## suada preview

`suada preview [DECK] [--editor NAME]`

Start a local, live-reloading preview. Save the deck, a chapter, a referenced source file or a stylesheet to see changes. If you edited a slide other than the one on screen, the preview moves to the first edited step. Press O to show all slides and F to enter or leave fullscreen. Alt-click a slide element to open the source in `vscode`, `cursor`, `zed` or `idea`. Select the location in an error to open that line. If `suada lint` would report the step on screen, a button such as **1 to improve** lists the problems and how to fix them. Rules that you turn off in `suada.yml` do not appear. Without `--editor`, Suada uses `EDITOR` if set. See [inspection tools](inspection.md).

```sh
suada preview deck.md --port 4100 --editor vscode
```

## suada check

`suada check [DECK]`

Compile and report source, layout and rendering errors without writing a distribution. A deck without errors also gets the `suada lint` warnings that need no browser, such as links to missing slides, table cells that Markdown drops and mistakes in CSS. Exit 1 on errors. Warnings alone pass. A clean check is silent in human format.

## suada lint

`suada lint [DECK]`

Measure every step in Chrome for problems such as overflow, small type, contrast and missing alternative text. Exit 1 on errors. Warnings alone pass. Browser checks and rendered document exports require Chrome or Chromium and the `ferrum` gem. Set `BROWSER_PATH` to select a browser executable.

## suada preflight

`suada preflight [DECK] [--screen WIDTHxHEIGHT] [--reserve-bottom PX] [--offline] [--report FILE]`

Check projection size, external resources, speaker notes and layout. Human output includes the canvas size. Warnings alone pass.

- `--screen` defaults to the deck canvas. `--reserve-bottom` reserves screen pixels for obstructions, default 0.
- `--offline` visits steps in both the directory and single-file versions.
- `--report` (alias `--visual`) writes a separate JSON file with projection data, measurements and offline visits. Keep this local report private.

```sh
suada preflight --edition stage --screen 1920x1080 --reserve-bottom 80 --offline --report venue.json
```

## suada explain

`suada explain CODE|RULE|COMPONENT`

Print a diagnostic explanation, for example `suada explain SU0220`. You can omit the `SU` prefix. The name of a [lint rule](configuration.md#lint), such as `overflow`, works as well. With the name of a built-in component, as in `suada explain bars`, the command prints its description and an example. An unknown name returns 2.

## suada layouts

`suada layouts [DECK] [--explain KEY[/STEP] | --snapshot | --diff]`

List layouts with their slot names, accepted content and arity. Choose at most one alternative.

- `--explain parse/4` prints the layout selection trace for step 4. Use `--explain parse` for the whole slide.
- `--snapshot` saves layout names by slide key and step number in `.suada/dispatch.json` beside the deck.
- `--diff` prints additions, removals and changed assignments against that snapshot and returns 1 for differences. Use the same edition for both runs.

## suada model

`suada model [DECK]`

Write the deck model as JSON to stdout, including slots, motion plans and source spans. The model can contain speaker notes. Treat it as authoring data.

## suada snippets

`suada snippets [DECK] --check|--update`

Choose one flag. `--check` compares quoted code against `suada-snippets.lock` and returns 1 for added, removed or changed excerpts. Changes outside an excerpt are informational. `--update` reports differences, writes the lock beside the deck and caches excerpt text in `.suada/snippets.json`. Keep that cache private. Use explicit slide keys and the same edition across checks. See [source excerpts](sources.md).

## suada trace

`suada trace INPUT --key KEY -o FILE [--range START-END] [--split N] [--map]`

Generate editable Markdown from [parser events, terminal recordings or benchmark CSV](sources.md). CSV input needs the `csv` gem. Regeneration stops if the destination has hand edits.

- `--range` selects a single one-based frame or an inclusive interval. The default is all frames.
- `--split` starts a new slide every 1–200 frames. Without it, more than 200 selected frames fail.
- `--map` prints a JSON mapping from event numbers and IDs to generated slide links.

```sh
suada trace expr.json --key parse -o parse.md --map > events.json
```

## suada translations

`suada translations [DECK] --target FILE [--update]`

Compare two decks by explicit slide keys and named steps. The JSON report lists missing, extra, stale, reviewed and identical states. Missing, extra or stale states return 1. After review, `--update` accepts all matching pairs in `FILE.suada-translation.lock`. Neither manuscript changes.

## suada compare

`suada compare [DECK] --left NAME --right NAME`

Write a JSON comparison of two editions to stdout. Differences are relative to the left edition and do not cause failure. The report includes text, links and asset details from both editions. Keep it private.

```sh
suada compare deck.md --left stage --right web > comparison.json
```

## suada present

`suada present [DECK] [--route NAME] [--limit TIME] [--record-run] [--recoverable] [--resume ID] [--remote] [--team] [--follow-edition NAME]`

Open the presenter and launch the audience view from it. Press O to pick a slide from thumbnails. The list includes slides with `skip`, so you can keep spare slides there for questions. If the deck sets `time`, the clock shows it next to the elapsed time and turns red when you run over. Press Space to start or pause it. The clock keeps its time if you reload the page. To start again from zero, pause it and select **Reset timer**. The windows keep showing the deck as it was when the command started. To present later edits, run the command again. Ordinary local presentation creates no run log. See [stage controls and recovery](stage.md).

- `--route` selects a stage route. The default is `main`, or non-skipped slides in source order when no routes are configured. Public editions reject explicit routes.
- `--limit` sets a positive clock limit. Plain integers mean minutes. Units can be combined, as in `1h5m30s`. The starting plan or deck time supplies the default when available.
- `--record-run` stores private visit timings under `.suada/runs/`. Finish with **End presentation**.
- `--recoverable` saves checkpoints. `--resume ID` restores a matching session behind a black screen with the clock paused. Review the position before projecting it.
- `--remote` listens on the network and prints role URLs and QR codes. Use a trusted network. The controller can see notes. The viewer can see the stage deck, including supplements.
- `--team` adds co-presenter and timekeeper links. `--follow-edition NAME` adds a reader link for a separate public edition. Both require `--remote` and a stage edition.

```sh
suada present deck.md --edition stage --remote --team --follow-edition web
```

## suada rehearse

`suada rehearse [DECK] [--from KEY] [presentation options]`

Use the [presentation options](#suada-present) with run recording enabled automatically. `--from KEY` begins a partial rehearsal on the selected route. To record timings for a public video, rehearse that edition without an explicit route.

```sh
suada rehearse --edition stage --route short --from parse --limit 5m
```

## suada build

`suada build [DECK] [-o DIR | --single-file FILE] [--watch] [--reader] [--base-url URL] [--manifest-version 2|3]`

Write a static viewer, slides, assets, manifest and outline to `dist/` by default. Each successful build prints the slide count and destination. Serve directory builds over HTTP. To make a file that opens with a double-click, use `--single-file`.

Readers can swipe between steps on a touch screen or use these keys. The viewer loads the next slide and its images in advance. Controls that cover the slide disappear after a short time. Move the pointer, tap the screen or press Tab to show them.

| Key | Action |
| --- | --- |
| Left and Right Arrow, Page Up and Page Down | Go to the previous or next step. |
| Space, Shift+Space | Go to the next or previous step. |
| Home, End | Go to the first or last slide. |
| O | Show all slides as thumbnails. Use the arrow keys and Enter to jump to one. |
| F | Enter or leave fullscreen. |
| Ctrl+P or ⌘P | Print the last step of every slide, one per page. The browser's Print menu command prints only the current step. |

- `--single-file` embeds the deck in one HTML file. Omit `-o` and `--base-url` in this mode.
- `--reader` adds a searchable reader with the slides' text, images, video and audio, either `read.html` or an embedded view. It skips a step when the next step repeats all of its content.
- `--base-url` sets an absolute HTTP or HTTPS URL for sharing and reader links. Omit query strings and fragments.
- `--manifest-version` defaults to 2. Version 3 adds motion plans and plugin and note metadata.
- `--watch` keeps rebuilding on input changes. Stop with Ctrl+C.

```sh
suada build --edition web --reader --base-url https://example.org/talk/ -o dist/web
suada build --edition web --single-file talk.html
```

## suada export

`suada export FORMAT [DECK] -o PATH`

Put the format immediately after `export`. Use a file for document and video exports, a directory for images or bundles. When it finishes, the command prints the number of slides and the path. Plugins may register additional formats.

PDF, PNG, WebP, handout and PPTX accept `--steps last|all|keyframes`. The default is `last` except for PPTX, which uses `all`. `keyframes` includes configured intermediate steps and the last step once. `--slides` limits these formats and video to a comma-separated list of slide keys, numbers and ranges, such as `--slides intro,3,5-8`. The export keeps deck order. PDF, handout and PPTX accept `--notes` for private copies. Public editions reject this flag.

### PDF

`suada export pdf deck.md --edition web --steps all -o talk.pdf`

Write a slide-sized PDF. With `--notes`, steps with speaker notes get separate notes pages.

### PNG and WebP

`suada export png deck.md --edition web -o images`

Use `png` or `webp` for one canvas-sized image per selected step. Filenames contain slide and step numbers. Re-exporting replaces managed files for that format, including images of slides you no longer select. Add `--scale 2` or `--scale 3` for sharper images on high-resolution screens. A 1280x720 canvas becomes 2560x1440 or 3840x2160.

### Handout

`suada export handout deck.md --edition web --steps keyframes -o handout.html`

Choose `.html` or `.pdf` for a reading copy with text and thumbnails.

### PPTX

`suada export pptx deck.md --editable --mixed --report losses.json -o talk.pptx`

Install `rubyzip`. The default embeds each page as an image. `--editable` converts supported text and tables to editable ones and places images, drawings and formulas as separate pictures. Decoration such as arrows, bars and background images becomes the slide background. Links to web pages, email addresses and other slides work in both modes. Add `--mixed` to keep affected pages as images when conversion would lose content or styling. `--report FILE` lists the mode and possible losses per page. `--scale N` sharpens the embedded images at the cost of a larger file.

### Video

`suada export video deck.md --edition web --fps 30 --hold 1.5s -o talk.mp4`

Install FFmpeg. Choose `.mp4`, `.webm` or `.gif`. The default walks through all steps without audio. Set a positive integer frame rate with `--fps` (default 30) and a positive hold in seconds with `--hold` (default 1.5). Automatic steps use their configured timing. To make a short clip, choose slides with `--slides`. `--scale 2` doubles the width and height for sharper text and takes longer to export.

`--run ID` uses a completed, matching recording in place of fixed holds. It cannot be combined with `--slides`. Only this mode accepts the following options.

- `--audio FILE` adds local audio to MP4 or WebM. The duration must match within one frame. Install ffprobe for this check.
- `--captions FILE` converts [timed JSON cues](editions.md#use-measured-timings) to a sibling `.vtt` file.
- `--chapters` creates a sibling `.chapters.vtt` file. Both timed text outputs need unused paths.

### Bundle

`suada export bundle deck.md --edition web --formats html,pdf,png --licenses credits.json -o delivery`

Choose a public edition and a new directory. `--formats` takes a comma-separated subset of `html,pdf,png`, defaulting to all three. HTML includes the reader. PDF and PNG use final steps. `--licenses` accepts a JSON object mapping local asset paths to public credit strings. The bundle includes `contents.json` with sizes, pages, fonts and credits.

## suada publish

`suada publish [DECK] [--dir DIR] -- COMMAND [ARG...]`

Verify a directory, default `dist/`, then run the command with its arguments. Put all Suada options before `--`. A project with editions requires a public edition and a matching local build receipt. Changed inputs or unexpected, missing or modified files stop publication. The command runs from the current working directory. Supply the output path to the command yourself if it needs one.

This example checks the build and prints a local message.

```sh
suada publish --edition web --dir dist/web -- ruby -e 'puts "Verified"'
```

## suada plugin-test

`suada plugin-test [DECK]`

Enable a plugin in the deck and run Chrome checks for normal display, reduced motion, print fallback and single-file viewing. The JSON result includes plugin versions and check outcomes. A failed check returns 1. See [plugin registration](api.md#experimental-plugins).

## suada migrate

`suada migrate [DECK] [--from marp|slidev|quarto] [--dry-run | -o FILE] [--download] [--notes legacy|step]`

Set `syntax_version: 1` and convert legacy glyph marker columns to grapheme positions. By default this rewrites the specified file in place and prints a confirmation. `--dry-run` prints the full proposed Markdown without writing. The notes mode stays unchanged unless you specify one. `-o FILE` writes a new file in the same folder and leaves the original as it is.

`--from marp` converts a [Marp deck](recipes.md#move-a-deck-from-marp), `--from slidev` a [Slidev deck](recipes.md#move-a-deck-from-slidev) and `--from quarto` a [Quarto presentation](recipes.md#move-a-deck-from-quarto) instead.

`--download` saves the images and backgrounds that the deck shows from the Web in `images/` and changes their addresses in the deck. A second run uses the files that are already there. An image that cannot be downloaded keeps its address and gives a warning. Without `--from` and `--notes`, nothing else in the file changes, so you can also use it on a chapter. Check that you may use the images before you share the deck.

## suada doctor

`suada doctor`

Print the Ruby version and platform, the versions of `ferrum`, Chrome, `rubyzip` and FFmpeg, and fontconfig availability. A missing optional tool is reported with a way to install it, without failing the command.

## suada lsp

`suada lsp`

Start the language server over stdin and stdout using LSP message framing and UTF-16 positions. Editors can request the diagnostics of `suada check` for unsaved text, quick fixes for misspelled names and for mistakes with one clear correction, such as `** bold **` or a `---` right below text, completion of attributes and their values, component names, settings, slide links and file paths, help for built-in components, navigation, rename and preview. Send `shutdown` before `exit` for a clean exit. An `exit` request without shutdown returns status 1.

## suada mcp

`suada mcp [--root DIRECTORY]`

Start the MCP server using newline-delimited JSON-RPC on stdin and stdout. It exits when stdin closes. The root defaults to the working directory. Clients supply workspace-relative Markdown paths. The tools include the syntax and component references, checking, linting, layout inspection, step rendering and public edition comparisons.

## suada version

`suada version` prints the installed version. Aliases are `suada -v` and `suada --version`.

## suada help

`suada help` or `suada` alone lists the commands. `suada help COMMAND` prints the options of one command. Use `suada COMMAND -h` or `suada COMMAND --help` for one command.
