# Suada syntax reference

A deck is a UTF-8 Markdown file. Its first section can be YAML frontmatter. The rest contains slides, steps, and standalone speaker notes. The [quick start](../README.md#start-a-talk) shows how to open a deck.

## Deck settings

Frontmatter starts and ends with a line containing `---`. The opening delimiter must be the first line. The settings form a flat YAML mapping with one scalar value per key.

| Key | Value | Default |
| --- | --- | --- |
| `layouts` | An HTML file or a directory of HTML files, relative to the deck or absolute. | The `layouts/` directory next to the deck, or the built-in layout when the directory is absent. |
| `css` | A CSS file or a directory of CSS files, relative to the deck or absolute. | The `css/` directory next to the deck, or the built-in stylesheet when the directory is absent. |
| `aspect_ratio` | `16:9` or `4:3`. | `16:9`. |
| `lang` | A language tag such as `ja` or `en-GB`. | `en`. |
| `breaks` | `true` renders soft line breaks as HTML line breaks. | `false`. |
| `time` | Planned duration in whole minutes or a duration such as `1h30m` or `45s`. | The sum of timed sections when present. |
| `transition` | The default entrance transition for a slide. One of `cut`, `fade`, or `morph`. | `cut`. |

## Slides and steps

A top-level Markdown thematic break starts a new slide. Use `---` on its own line with blank lines around it. A Setext underline stays part of its heading. Top-level slide content supports headings, paragraphs, lists, block quotes, tables, code blocks, and standalone images. Raw HTML and footnotes are unsupported in deck Markdown.

Use one standalone HTML comment containing a JSON object to configure a slide. Put the comment in the first step, outside slot and callout groups.

| Key | Value |
| --- | --- |
| `key` | A unique slide key made of lowercase ASCII letters, digits, and hyphens. Suada otherwise derives a key from the first heading or uses `slide-N`. |
| `layout` | The name of an HTML layout file without its extension. |
| `transition` | The entrance transition for the first step. Overrides the deck setting. |
| `section` and `time` | A section name and duration. Put both on the first slide of each section. If the deck has sections, its first slide must start one. The section durations must equal `time` in frontmatter when it is set. |
| `skip` | `true` skips the slide during presentation. The slide stays in the build. |
| `draft` | `true` omits the slide from the build. A draft cannot start a section or also have `skip: true`. |

An ordinary standalone HTML comment is a private speaker note. Suada collects notes from every step into the slide's notes. Preview and presenter views use the local notes. The static distribution contains no note text.

A line beginning with `+++` introduces the next step of the slide. A slide can have up to 200 steps.

| Step attribute | Effect |
| --- | --- |
| `carry` | Keeps slot content from the preceding step until the current step replaces that slot. Without `carry`, each step supplies its own content. |
| `layout=name` | Uses a named layout for this step. Overrides the slide layout. |
| `transition=morph`, `transition=fade`, or `transition=cut` | Sets the transition into this step. Later steps default to `morph`. |
| `auto=800` | Advances to this step after 800 milliseconds on the preceding step. Accepts whole milliseconds from 0 through 60,000. |

The following is the complete [steps fixture](../spec/fixtures/decks/steps/deck.md). The two steps have addresses `#sum` and `#sum/2`.

```markdown
<!-- {"key":"sum"} -->
# Add two terms

- Start with 2.

+++ {carry}

- Start with 2.
- Add 3.
```

## Layout contracts

A layout file has a single root `<section>`. Each `<slot>` declares a unique `name`, an `accepts` value, and an `arity`. Slot names use lowercase ASCII letters, digits, and hyphens. Slots cannot nest.

| `accepts` | Content |
| --- | --- |
| `inline` | The inline contents of a Markdown heading. |
| `blocks` | Headings, paragraphs, lists, block quotes, and tables. |
| `list` | Lists. |
| `code` | Code blocks. |
| `image` | Standalone images. |
| `text` | Reserved. Accepts no content. |

| `arity` | Number of items |
| --- | --- |
| `1` | Exactly one. |
| `0..1` | Zero or one. |
| `1..*` | One or more. |
| `0..*` | Any number. |

Suada sends the shallowest heading to `title`, code blocks to `code`, and other blocks to `body`. A standalone image goes to the layout's only image slot. Use an explicit group when the layout has several image slots. An image must occupy its own Markdown paragraph. Supported files are PNG, JPEG, GIF, WebP, and SVG. Images must stay inside the deck directory. SVGs need positive, absolute width and height.

Use `::: {slot=name}` and a closing `:::` to assign blocks to a slot. An empty slot group clears carried content if the slot accepts zero items. Groups stay within one step and cannot nest.

The step layout takes precedence over the slide layout. With neither specified, Suada chooses the only layout in the deck or the only layout whose contracts fit. Select a layout explicitly if several fit. View the choices for a step with `suada layouts DECK --explain KEY/STEP`. The [steps fixture layout](../spec/fixtures/decks/steps/layouts/basic.html) uses `title` and `body` slots. The [motion fixture](../spec/fixtures/decks/motion/deck.md) uses custom code slots and layout changes.

## Motion attributes

Attribute groups use braces and spaces between attributes. A flag has no value. Quote a value with single or double quotes when it contains spaces. Keys and tones use lowercase ASCII letters, digits, and hyphens.

Use `[text]{k=name}` to identify an inline span across steps. An explicit key must be unique in the step. Wrap an entire Markdown link as `[[label](url)]{k=name}`. Layout elements can declare a key with `data-k` outside slots. During a `morph`, matching keys move between positions. Suada also matches unchanged blocks such as paragraphs and list items. A direct link or reduced-motion preference displays the final state immediately.

| Inline span attribute | Effect |
| --- | --- |
| `k=name` | Gives a span a key. |
| `from=name` | Starts a span at a named element in an earlier state. |
| `in=fade`, `in=rise`, `in=draw`, or `in=none` | Sets the entrance style. |
| `delay=200` | Delays the entrance by 200 milliseconds. Accepts whole milliseconds from 0 through 5,000. |
| `mark=a` | Highlights a span with tone `a`. |
| `wipe` | Draws the highlight across the span. Requires `mark`. |

A code fence can declare a Rouge language followed by an attribute group. Fences also accept `k`, `in`, and `delay`.

| Code fence attribute | Effect |
| --- | --- |
| `glyphs` | Gives each grapheme cluster an identity for code motion. |
| `from=name` | Uses the named source element for code motion. Requires `glyphs`. |
| `flow` | Traces replacement glyphs back to the source block. Requires `glyphs`. |
| `mark-a='11 + 5'` | Marks a unique literal substring in tone `a`. Requires `glyphs`. |
| `mark-a='2:1-4'` | Marks an inclusive range on line 2. Lines and columns start at 1. Columns count grapheme clusters. Separate multiple ranges with spaces. |
| `wipe=a` | Draws the highlight for tone `a`. For multiple tones, quote a space-separated list. Each tone needs a corresponding `mark-TONE` attribute. |

A callout is one Markdown paragraph inside `::: {call=target}` and a closing `:::`. Targets must have explicit keys in the current step. Quote a space-separated list to target multiple elements. Use `tone=b` to choose a tone and `below` to place the callout below its targets.

The [motion fixture](../spec/fixtures/decks/motion/deck.md) includes `marker`, `callout`, and `derive` slides. See the [motion catalog](motion-catalog.md) for their expected behavior.

## CSS selectors

Suada combines CSS files in filename order. It checks references to slide keys, step numbers, slot names, explicit element keys, and tones.

| Selector | Target |
| --- | --- |
| `[data-slide-key="eclipse"]` | The step sections of a named slide. |
| `[data-step="2"]` | The second step. Add a slide selector to limit it to one slide. |
| `.slot-title` | A rendered title slot. |
| `[data-k="target"]` | An explicitly keyed element. Auto-generated keys are unavailable to CSS. |
| `.suada-mark[data-tone="a"]` | A marker of tone `a`. |
| `.suada-call[data-tone="b"]` | A callout of tone `b`. |
| `.suada-plate` | A code plate behind moving text. |

Set `--suada-morph-duration` or `--suada-enter-lag` on a slide to adjust its timing. The [eclipse stylesheet](../site/eclipse/css/eclipse.css) styles the steps of a single slide.

## Diagnostics

Build errors and layout warnings exit with status 1. Invalid options exit with 2. Unexpected errors exit with 3. A publisher returns the delegated deployment's exit status after the distribution passes validation.

`suada build DECK --format json` writes a versioned diagnostic object to standard error on a build failure. Each diagnostic has an `SU` code with four digits, the message, a source span when available, and a hint for correcting the error. The default `human` format prints a source location and a hint. See the [JSON diagnostic schema](../lib/suada/schemas/diagnostics.json).
