# API reference

Use [Ruby](#ruby) to validate or build a deck, the [manifest](#manifest) to read a distribution and the [browser API](#browser) to control a viewer. You can also [enable bundled plugins](#experimental-plugins), [write a plugin](#write-a-plugin) or [call MCP tools](#call-mcp-tools).

The examples use the [parser talk](editions.md) with a public edition called `web`. Its `parse` slide has a fourth step named `shift-plus`. Slide indexes start at zero. Step numbers start at one.

## Ruby

Load the gem with `require "suada"`. All four entry points accept a Markdown path and an optional edition name. Omitting the edition includes all non-draft slides, including those marked `skip`. Choose a public edition explicitly when preparing a distribution.

| Call with defaults | Return value |
| --- | --- |
| `Suada.diagnostics("deck.md", edition: nil, warnings: false)` | An array of up to 50 `Suada::BuildError` objects. An empty array means validation passed. For a deck without errors, `warnings: true` returns the warnings of `suada check`. |
| `Suada.compile("deck.md", edition: nil)` | A `Suada::Deck::Rendered` with the selected slides, CSS and assets. |
| `Suada.model("deck.md", edition: nil)` | A `Suada::Model::Deck` with structured content and motion plans. |
| `Suada.build("deck.md", out: "dist", edition: nil, reader: false)` | A distribution result with `out_dir` (a `Pathname`) and `slide_count` (an integer). |

### Validate before building

```ruby
require "suada"

issues = Suada.diagnostics("deck.md", edition: "web")
unless issues.empty?
  warn Suada::Diagnostics.report(issues, format: "human")
  exit 1
end

result = Suada.build("deck.md", edition: "web", out: "dist/web", reader: true)
puts "#{result.slide_count} slides in #{result.out_dir}"
```

`reader: true` adds `read.html` to the interactive distribution. Use a dedicated output directory. A build can raise `Suada::BuildError` for a compilation or file error, or `Suada::UsageError` for an unsuitable output location.

For an editor, read `issue.diagnostic`. It provides a stable `code`, `severity`, `message`, `help`, a `span`, related locations and suggested fixes. Location fields can be `nil`. To emit [versioned diagnostics](../lib/suada/schemas/diagnostics.json), use `Suada::Diagnostics.json(issues, base_dir: Dir.pwd)`. The report formats are `human`, `json`, `sarif` and `github`.

### Find a rendered step

```ruby
require "suada"

deck = Suada.compile("deck.md", edition: "web")
slide = deck.slides.find { |item| item.key == "parse" }
number = deck.step_names.fetch(slide.key).fetch("shift-plus")
step = slide.steps.fetch(number - 1)
puts [slide.title, step.number, step.layout, step.transition].join(" / ")
puts step.html
```

`slide.html` contains every step in order. `step.html` contains one section. Look up `deck.traces["parse/4"]` to see how the layout was selected. `deck.assets` maps distribution paths to local files.

### Read structured content

Use `Suada.model("deck.md", edition: "web").to_json` or `suada model deck.md --edition web` for `suada.model/1`.

| Object | Fields to read |
| --- | --- |
| Deck | `version`, `settings`, `slides` |
| Slide | `key`, `index`, `section`, `notes`, `steps`, `span` |
| Step | `number`, `layout`, `transition`, `auto`, `slots`, `notes`, `plan`, `span` |
| Slot node | `id`, `kind`, `key`, `text`, `attrs`, `children`, `span` |

Each slot name maps to an array of nodes. A node's `text` includes its descendants. Use either that text or a traversal of `children` to avoid duplicating content. The model can include private notes, source paths and line numbers. Keep it in the authoring workspace.

### Compile unsaved changes

Reuse a session across editor updates. Pass the root Markdown as `text:`. For chapter edits, pass a map of absolute filenames to UTF-8 strings as `unsaved:`. The example substitutes text in memory.

```ruby
require "suada"

session = Suada::Pipeline::Session.new("deck.md", edition: "stage", preview: true)
chapter = File.expand_path("parse.md")
edited = File.read(chapter, encoding: "UTF-8").sub("1 + 2", "1 + 2 = 3")
draft = session.compile(unsaved: { chapter => edited })
p draft.origins.first
```

`preview: true` adds source line information to the rendered HTML. Keep that HTML and `origins` private. Compare `input_digest` for source changes, `display_digest` for projected content and `plan_digest` for changes that also affect routes, budgets or named steps. A speaker-note edit can invalidate a build receipt while leaving the displayed slide unchanged.

## Manifest

`Suada.build` writes `manifest.json` version 2. To inspect a [version 3 manifest](../lib/suada/schemas/manifest-v3.json) in memory, call `Suada::Manifest.for(deck, version: 3)` on a compiled deck. This returns a Ruby hash with symbol keys. To write version 3, run the CLI.

```sh
suada build deck.md --edition web --manifest-version 3 -o dist/web
```

Both versions give the canvas size in pixels (`canvasWidth`, `canvasHeight`) and the ordered `slides` array. Each slide has an `index`, `key`, fragment path `src`, step count `steps`, initial `transition`, `skip` and `hasNotes`. The manifest contains no note text. If the deck has named steps, `steps.json` maps each slide key to its step names and numbers.

### Read a motion plan

In version 3, `plans[slideKey][stepNumber - 1]` describes the target step. For example, `plans.parse[3]` describes step 4. Treat generated element keys as opaque strings.

| Field | Entries |
| --- | --- |
| `persist` | Keys shared with the prior state in a morph. |
| `enter` | Objects with `key`, entry effect `in` and `delay` in milliseconds. |
| `exit` | Keys leaving the prior state. |
| `derive` | Objects with `key`, source key `from` and source step `fromStep`, which may be null. |

Version 3 also supplies `notesVersion` (1 for legacy notes, 2 for step notes) and `plugins` with each runtime's `src` and `integrity`. Version 2 includes `plugins` when runtimes are present.

## Browser

The interactive viewer installs a frozen `window.Suada` object. Run the examples in the browser console once the first slide appears. In a plugin runtime, subscribe during initialization to receive the first events.

### Navigate by slide and step

```js
const api = window.Suada;
const stop = api.on("step", ({key, step, steps}) => console.log(key, step, steps));
await api.navigate({key: "parse", step: 3});
await api.navigate("next");
console.log(api.state());
stop();
```

| Member | Behavior |
| --- | --- |
| `version` | The Suada version that generated the deck. |
| `state()` | A snapshot with `key`, `index`, `step` and `steps`. |
| `navigate(target)` | Returns a promise. Use `"next"`, `"prev"`, `"first"`, `"last"`, `{key, step}` or `{index, step}`. |
| `on(event, handler)` | Subscribes to future events and returns a function that unsubscribes the handler. |
| `asset(src)` | Resolves a packaged asset for the current distribution, falling back to `src`. |
| `registerTransition(name, handler)` | Registers a browser transition for a [plugin runtime](#add-a-browser-transition). |

Use a numeric step with `navigate`. The standalone viewer defaults to step 1, clamps integer steps to the available range and ignores unknown slide keys. Link to a named step with `#parse/@shift-plus` or to a numbered step with `#parse/4`. During a live session, navigation follows the session's authority and route rules.

### Observe changes

| Event | Handler argument |
| --- | --- |
| `mount` | `{root, key, index, step, steps}`. Use the mounted shadow root to query the slide's DOM. |
| `slide` | `{key, index, total, previousIndex, step, steps, previousStep, direction}` when the slide changes. |
| `step` | The same fields on each navigation, including a change of slide. |

The viewer emits `mount` before updating the current position. Read the event argument there. Use `step` to observe the updated position. A transition can still be running when the handler fires.

### Record a transition

`window.suadaTimeline` controls frames independently of normal navigation. Draw the starting state first, then draw the destination with a direction. Both calls below use slide index 1 in the public parser talk.

```js
const timeline = window.suadaTimeline;
await timeline.show(1, 3);
const duration = await timeline.show(1, 4, 1);
timeline.seek(duration / 2);
// Capture the midpoint here.
timeline.seek(duration);
```

`show(index, step = 1, direction = 0)` pauses at time zero and resolves to the duration in milliseconds. Use `1` for forward, `-1` for backward and `0` for a cut. Reduced motion and cuts yield zero duration. An invalid index or step rejects with `RangeError`. `seek(milliseconds)` accepts finite nonnegative times and lets you revisit earlier frames. Timeline draws leave the URL unchanged and do not send `slide` or `step` events.

## Experimental plugins

Select only the plugins the deck uses. A deck can enable several in the same frontmatter field, such as `plugins: qr mermaid ruby-wasm`.

````markdown
---
plugins: qr
---
# Get the slides

```qr {alt='Slides at example.org/talk'}
https://example.org/talk
```
````

| Bundled plugin | Input and requirements |
| --- | --- |
| `qr` | A `qr` fence becomes an SVG. Give the code an `alt` description. Without one, Suada uses the encoded text. |
| `mermaid` | A `mermaid` fence requires `alt`. Set `SUADA_MERMAID_JS` to a local standalone Mermaid build. Suada uses Ferrum and Chrome to render an SVG. |
| `ruby-wasm` | Set `SUADA_RUBY_WASM` to a local Ruby WASI reactor. Add `{run}` to a `ruby` fence to show **Run Ruby**. The build includes the runtime. You can also supply a [recorded result](sources.md#keep-a-recorded-result-for-a-live-ruby-demo). |

Third-party plugins run Ruby code during compilation. Install only gems you trust, list their short names in the space-separated environment variable `SUADA_TRUSTED_PLUGINS` and select them in frontmatter. For example, the gem `suada-plugin-caption` uses `plugins: caption` and `SUADA_TRUSTED_PLUGINS=caption`.

## Write a plugin

Register the short name once in the gem's `lib/suada-plugin-caption.rb`. The following plugin turns a `caption` fence into a paragraph and escapes its contents.

```ruby
Suada.plugin "caption" do |plugin|
  plugin.supports("html", "single-file", "static", "reduced", "public")
  plugin.fence "caption" do |input, context|
    context.paragraph(input.source.chomp)
  end
end
```

### Choose a hook

Use lowercase names starting with a letter. Separate words with hyphens. A name must be unique within its hook type.

| Registration | Callback contract |
| --- | --- |
| `plugin.fence("caption")` | Receives `input, context`. Return one Suada fragment for the code fence. |
| `plugin.directive("card")` | Receives `input, context`. For a block beginning with `::: {card=Unit}`, read `input.attrs[:value]` for `"Unit"`. Return one fragment. |
| `plugin.slot_type("card", accepts: :blocks)` | Receives one fragment accepted by the base slot type. Return a boolean to narrow the match. |
| `plugin.transform` | Receives `model, context`. Return a `Suada::Model::Deck` for model output, v3 motion plans and custom backends. |
| `plugin.lint("cards-total")` | Receives a Ferrum page containing all steps and a context. Return an array of hashes with a string `"message"` key. Add `"key"`, `"step"` or `"line"` to locate a finding. |
| `plugin.backend("cards")` | Receives `input, context`. Write the requested file to `input.fetch(:out)`. The other keys are `:rendered`, `:model` and `:options`. Invoke with `suada export cards deck.md -o cards.json`. |

For fences and directives, `input` exposes `source`, `attrs` and `line`. Use `context.paragraph(text)` for plain text, or `context.image(bytes, alt: description, extension: "svg")` for SVG or PNG. Use `context.cache(key) { bytes }` to reuse generated bytes across builds. Include every input that affects the result in the key. The cache also accounts for plugin name and version.

Returning an HTML string requires both `plugin.trusted_html` and a frontmatter entry such as `trusted_html: caption`. Suada sanitizes the result. This permission is separate from permission to load the gem.

### Declare formats and assets

Call `plugin.supports` once. The standard names are `html`, `single-file`, `static`, `reduced`, `public`, `pdf`, `png`, `webp`, `pptx`, `handout` and `video`. Include the names of any custom backends. A declaration limits the outputs the plugin can use. Older plugins without a declaration work in ordinary decks. A public edition requires every plugin to declare `public`.

`plugin.asset(path)` returns a packaged asset path. Use `plugin.asset(path, public: true)` for files that may ship with a public edition. Runtime modules are automatically public. Review these files even when the edition omits slides.

### Add a browser transition

Inside the registration block, call `plugin.runtime("lib/tilt.js", transitions: ["tilt"])`. The file must be a standalone `.js` or `.mjs` module inside the gem. Suada packages it with a SHA-256 integrity digest and calls its default export with the browser API.

```js
export default function (api) {
  api.registerTransition("tilt", ({to, play, duration, direction}) => {
    play(to, [
      {transform: "rotate(" + 3 * direction + "deg)"},
      {transform: "none"}
    ], duration);
  });
}
```

Set `transition: tilt` on the deck after enabling the plugin. The handler receives the outgoing and incoming sections (`from`, `to`), `direction`, `duration`, `easing` and `play`. Call `play(element, keyframes, duration, delay = 0, easing = "ease-out")` during the handler so the viewer can seek and cancel the animation. Durations and delays are in milliseconds. Built-in names `cut`, `fade` and `morph` are reserved. Keep the final slide readable when the browser requests reduced motion.

### Test a plugin

With the plugin installed and enabled, run `suada plugin-test deck.md` with Chrome and Ferrum. The `suada.plugin-test/1` report lists plugin versions and checks for `normal`, `reduced`, `single-file` and `static`. Browser checks visit every step and return to the first. Print checks cover page order, visible text, decoded images and static media alternatives. Add tests for your plugin's own output and behavior. The [cards example](../spec/fixtures/plugins/suada-plugin-cards/lib/suada-plugin-cards.rb) combines these hooks in one gem.

## Call MCP tools

Configure a stdio client to launch `suada mcp --root /absolute/path/to/decks`. With Bundler, prefix the command with `bundle exec`. The default root is the working directory. Each `path` must name a readable `.md` file inside the root using a relative path.

### Choose a tool

The server exposes both authoring and public-edition tools. A client connected to the server can call the authoring tools on the full workspace. Use a workspace appropriate for that client.

| Tool | Required arguments | Result |
| --- | --- | --- |
| `syntax` | None | Markdown syntax reference for the installed version. |
| `check` | `path` | JSON diagnostics, including a `diagnostics` array to inspect for errors. |
| `layouts` | `path` | JSON array of layout names, priorities and slot contracts. |
| `explain` | `path`, `key`, `step` | Text explaining layout selection at that step. |
| `render_step` | `path`, `key`, `step` | Base64 PNG in an image content block. Requires Chrome and Ferrum. |
| `public_outline` | `path`, `edition` | JSON array of slide keys, titles, step counts, text, links, media, byte counts and digests. |
| `compare_steps` | `path`, `edition`, `left`, `right` | JSON with the two rendered steps and a `changed` list of element keys. Optionally pass `visual: true` for a pixel count. |

Use a positive integer for `step`. The two edition tools require a public edition. Pass addresses such as `parse/3` or `parse/@shift-plus` for comparisons. The `changed` list reflects additions, removals and differences in keyed text or its parent's text. To detect purely visual differences, request `changedPixels` with `visual: true`. This counts differing pixels at the deck canvas size using local Chrome and Ferrum. Local fonts affect the result.

### Send a comparison request

For a direct stdio integration, send one JSON-RPC message per line. Initialize the connection, wait for the server's response, then send the initialized notification. Use `tools/list` for the available input schemas.

```jsonl
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"deck-review","version":"1"}}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"compare_steps","arguments":{"path":"deck.md","edition":"web","left":"parse/3","right":"parse/@shift-plus"}}}
```

Check the top-level `error` for protocol failures and `result.isError` for tool failures. For JSON results, parse `result.content[0].text`. For `render_step`, decode `result.content[0].data` using base64. Closing stdin ends the server.

## Compatibility defaults

New builds default to strict layout dispatch, legacy notes and manifest version 2. Use `dispatch: ranked` or `notes: step` in frontmatter to opt in. See the [compatibility guide](compatibility.md) for runtime requirements.
