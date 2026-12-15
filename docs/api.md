# API reference

## Ruby

`Suada.compile(path)` returns a compiled deck and raises a `Suada::BuildError` on failure. `Suada.diagnostics(path)` returns the `BuildError` instances that can be recovered during one validation pass. Each exposes a `diagnostic` with a stable `SU` code, a message and an optional source span. See the [diagnostic schema](../lib/suada/schemas/diagnostics.json).

`Suada.model(path)` returns the versioned `suada.model/1` representation. Use `suada model deck.md` to inspect the same data as JSON. The model includes private notes, source locations and slot contents. Use it within a trusted workspace.

### Compile an edition

`Suada.compile`, `Suada.diagnostics`, `Suada.model` and `Suada.build` accept an optional `edition:` keyword. The edition is selected before layout and motion. Omit it to include all non-draft slides. Review [edition configuration](editions.md) before distributing a deck.

```ruby
deck = Suada.compile("deck.md", edition: "web")
p deck.step_names.dig("parse", "shift-plus") # 4
Suada.build("deck.md", out: "dist/web", edition: "web", reader: true)

session = Suada::Pipeline::Session.new("deck.md", edition: "stage")
draft = session.compile(unsaved: { File.expand_path("rest.md") => edited_markdown })
p draft.origins
```

Use the same session for successive edits. The unsaved map contains absolute filenames and UTF-8 text. Keep source origins, input paths, models and comparison reports private. The rendered deck exposes separate `input_digest`, `display_digest` and `plan_digest` values. A speaker-note edit invalidates a build receipt but leaves the projected content unchanged.

### Public MCP tools

Pass a workspace-relative Markdown `path` and a public `edition` to `public_outline` for a list of slide keys, titles, step counts, text, links and media. For `compare_steps`, also pass `left` and `right`, for example `"parse/3"` and `"parse/@shift-plus"`. The response includes the two layouts, text, render hashes and changed element keys. Add `"visual": true` to measure `changedPixels` in Chrome with Ferrum. This counts exact raster differences at the deck canvas size. Results depend on local fonts. The two tools reject stage editions. Existing authoring tools still work with the full workspace.

## Manifest

`suada build deck.md --manifest-version 3` writes the public v3 manifest. The default is v2. Both versions include canvas dimensions, slide keys, step counts and fragment paths. V3 also includes each step's `persist`, `enter`, `exit` and `derive` lists in `plans`, alongside `notesVersion` and `plugins`. `hasNotes` indicates that a slide has notes. The manifest contains no note text.

The [manifest v3 schema](../lib/suada/schemas/manifest-v3.json) defines its fields. The first entry of `plans[slideKey]` describes step 1. Plan delays are in milliseconds. Treat generated motion keys as opaque strings.

## Browser

The interactive deck's main viewer installs the frozen `window.Suada` API. Slide indexes start at zero and step numbers start at one.

```js
const stop = window.Suada.on("step", position => console.log(position.key, position.step));
await window.Suada.navigate({key: "total", step: 1});
window.Suada.state();
stop();
```

`navigate` also accepts `next`, `prev`, `first`, `last` or `{index, step}`. `on` accepts `slide`, `step` and `mount` and returns an unsubscribe function. `version` is the Suada version that generated the deck.

For recording, await `window.suadaTimeline.show(index, step, direction)` to pause the transition at its start. Pass `1` for forward, `-1` for backward and `0` to cut. `seek(milliseconds)` displays the transition at that time, clamped to its duration.

## Experimental plugins

The registry methods and browser hooks documented here form the proposed Suada 1.0 API. The bundled Mermaid and Ruby WASM integrations remain experimental.

Select plugins in frontmatter with `plugins: qr mermaid ruby-wasm`. Activate only the ones the deck uses. Third-party Ruby gems also require operator permission in `SUADA_TRUSTED_PLUGINS`, a space-separated list of names.

| Bundled plugin | Use |
| --- | --- |
| `qr` | Put the value in a `qr` code fence and set an `alt` description. |
| `mermaid` | Set `SUADA_MERMAID_JS` to a local standalone Mermaid build. Put the diagram in a `mermaid` code fence with an `alt` description. Suada renders it to SVG using Chrome. |
| `ruby-wasm` | Set `SUADA_RUBY_WASM` to a local Ruby WASI reactor. Add `{run}` to a `ruby` code fence to show a **Run Ruby** button. The runtime is copied into the build. |

An installed `suada-plugin-NAME` gem registers itself in `lib/suada-plugin-NAME.rb`. For example, a gem called `suada-plugin-caption` can add a fence named `caption`.

```ruby
Suada.plugin "caption" do |plugin|
  plugin.supports("html", "single-file", "static", "reduced", "public")
  plugin.fence "caption" do |input, context|
    context.paragraph(input.source)
  end
end
```

The registry supports `fence`, `directive`, `slot_type`, `lint`, `transform`, `backend` and `runtime`. Return a supported Suada fragment from a fence or directive. `transform` receives a deck model and can return an updated model for `suada model`, v3 planning and custom exports. Register a browser runtime with `plugin.runtime("lib/runtime.js", transitions: ["example"])`. The runtime is a standalone ES module whose default export receives `window.Suada`. Use `on` for events and `registerTransition` for declared transition names. Suada includes an integrity digest when it packages the module.

See the [example plugin gem](../spec/fixtures/plugins/suada-plugin-cards) for slot predicates, a custom output backend, a lint rule and a browser runtime.

Declare supported outputs once with `plugin.supports`. The standard names are `html`, `single-file`, `static`, `reduced`, `public`, `pdf`, `png`, `webp`, `pptx`, `handout` and `video`. Add custom backend names to this list when registering them. Suada rejects an undeclared export before writing it. Older plugins without a declaration work in ordinary decks. A public edition requires every plugin to declare `public`.

Register an additional file with `plugin.asset(path)`. Only `plugin.asset(path, public: true)` and runtime modules are automatically packaged for public editions. Review these files for private data, even when some slides are excluded.

Run `suada plugin-test deck.md` on a small deck with your plugin enabled. It requires Chrome and returns JSON with plugin versions and check results. The browser visits every step and revisits the first in normal, reduced motion and single-file modes. See the [print fallback checks](sources.md#check-a-plugins-print-fallback) for page order, visible content and images. Also verify your plugin's expected text, behavior and appearance in its own tests.

## Compatibility defaults

New builds default to strict layout dispatch and legacy notes. Set `dispatch: ranked` or `notes: step` on a deck to opt in. Set `--manifest-version 3` when your consumer reads the additional fields.
