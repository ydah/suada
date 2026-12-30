# Project configuration

Put `suada.yml` beside the root Markdown file to combine chapters, select slides for different audiences, plan presentation routes or change lint severities. The file is optional. Keep deck-wide settings such as language, canvas size, theme and plugins in the root file’s [frontmatter](syntax.md#deck-settings).

## suada.yml

Use a single UTF-8 YAML document with a mapping at the top level. The only top-level keys are `chapters`, `editions` and `lint`. All are optional. Use `{}` for an empty configuration. Duplicate keys, unknown settings and YAML aliases are rejected. Quote names that YAML could interpret as numbers or booleans, such as `"on"` and `"off"`.

This complete configuration works with a writable copy of the [parser example](editions.md). The first slide comes from `deck.md`. The two chapters supply the remaining four slides.

```yaml
chapters: [parse.md, rest.md]

editions:
  stage:
    purpose: stage
    include: [intro, parse, walk, detail, close]
    routes:
      main:
        slides: [intro, parse, walk, close]
        budget: {intro: 1m, parse: 3m, walk: 3m, close: 2m}
      short:
        slides: [intro, parse, close]
        budget: {intro: 1m, parse: 3m, close: 2m}
  web:
    purpose: public
    include: [intro, parse, close]
    css: css/
    keyframes: {parse: [3, 4, 6]}

lint:
  missing-alt: error
  unused-layout: off
```

## Chapters

`chapters` defaults to `[]`. List Markdown files in reading order. Each path is relative to the root Markdown file’s directory and must resolve to a file inside it. A chapter starts a new slide and can contain several complete slides. Omit frontmatter in chapters and replacement files. Relative image, media and [source excerpt](sources.md) paths start in the directory of the file that uses them.

Suada parses the root file and all chapters, removes drafts, then checks slide keys and section timing across the combined manuscript. Keep [slide keys](syntax.md#slides-and-steps) unique across files. An edition can omit a slide, but a syntax error in that slide can still prevent compilation.

## Editions

`editions` defaults to `{}`. Name each edition with a lowercase ASCII letter followed by zero or more lowercase letters, digits or hyphens. Choose one by name with `--edition`. The name `web` is arbitrary. Its `purpose` determines how Suada handles notes and publishing.

**Omitting `--edition` includes every non-draft slide**, even when the project defines a public edition. Skipped slides remain in the output. Use an explicit list for anything you intend to distribute.

| Field | Required | Meaning |
| --- | --- | --- |
| `purpose` | Yes | `stage` allows routes and retains presenter notes. `public` removes speaker notes and rejects exports with `--notes`. |
| `include` | Yes | A nonempty list of explicit slide keys in source order, each used once. Inferred keys and drafts cannot be selected. |
| `replace` | No | Map included keys to replacement Markdown files. By default Suada uses the original slides. |
| `css` | No | Override the deck’s stylesheet selection with a CSS file or directory inside the deck or active theme. A directory loads its directly contained CSS files in filename order. |
| `keyframes` | No | Map included keys to lists of intermediate or final step numbers for selected exports. Defaults to `{}`. |
| `routes` | No | Define the available [presentation routes](#routes) for a stage edition. |

For example, add `replace: {close: answer.md}` under `web` to change the conclusion. Use the same path rules as for chapters. The file must contain exactly one non-draft slide with the explicit key `close`. Its position stays the same. Check links and named steps against the replacement.

A gap in the selected slides forces a cut into the next included slide. A partially retained section loses its original time budget. A public edition also drops the section label if the slide introducing it is absent.

## Routes

Without `routes`, the default `main` route visits the included slides in order, omitting slides marked `skip`. Explicit routes use the same naming rules as editions and must define `main`.

- `slides` is required. For `main`, list one or more keys from `include` in order without duplicates. Other routes use keys from `main` in the same order and must end on its last slide.
- `budget` is optional per route. If present, give every slide on that route exactly one positive duration. A bare integer means minutes. For hours, minutes and seconds, use whole numbers with lowercase units in that order, such as `1h5m`, `1m30s` or `45s`. Zero totals, fractions and spaces are invalid.

In the example, `detail` remains available for questions. The short route saves three minutes by omitting `walk`. Select it with `suada rehearse deck.md --edition stage --route short`. See [rehearsal and recovery](stage.md) for clock limits, estimates and switching routes.

## Keyframes

Step numbers start at 1 and cannot exceed the slide’s step count after replacement. A slide can have up to 200 steps. With `--steps keyframes`, Suada emits the selected steps and the final step once each in source order. Slides with no selection contribute only their final step.

The example exports five frames, one each for `intro` and `close` and three for `parse`. PDF, PNG, WebP and handout default to `--steps last`. PPTX defaults to `--steps all`. Selecting keyframes leaves the interactive deck unchanged.

```sh
suada export handout deck.md --edition web --steps keyframes -o selected.pdf
```

## Lint

`lint` applies across editions. Set each rule to `error`, `warning` or `off`. Omitted rules keep their defaults. The values change severity only. Registered plugin rules default to `warning`.

| Rule | Default | Triggers when |
| --- | --- | --- |
| `overflow` | `error` | Checked content or text exceeds its boundary by more than 1 canvas pixel, text overlaps the footer or page number, the left side covers the right side in the `columns` layout, or text in the default layout leaves too little height for an image or video. |
| `min-font-size` | `warning` | Visible text is smaller than 24 px at a 1280 px canvas width, scaled in proportion to width. |
| `contrast` | `warning` | Measurable text contrast falls below 4.5:1, or below 3:1 on a quarter of the `background` photo behind the text. |
| `missing-alt` | `warning` | An image lacks alternative text, has an empty description or has Marp keywords such as `bg` or `w:200` in it. |
| `word-count` | `warning` | A step contains more than 80 words according to browser segmentation. A single hiragana, such as a particle, does not count. |
| `font-not-loaded` | `warning` | The first requested font family has a failed font face and no loaded face. |
| `unused-layout` | `warning` | No step in the selected deck uses a layout from the deck's own directory. |
| `heavy-motion` | `warning` | A step contains more than 500 motion glyphs. |
| `lost-text` | `warning` | Some text does not appear on the slide: a table cell beyond the last column, a footnote that no text on its slide refers to, a second footnote with the same name, a line such as `[Note]: Free` that Markdown reads as a link definition, the end of a setting such as `title: Meetup #3`, which YAML reads as a comment, the caption of an image in the middle of text, or everything between a comment without its `-->` and the end of the next comment. |
| `moved-text` | `warning` | Text after a code block or an image appears above it on the slide. Put the text into [`::: {slot=below}`](syntax.md#layout-contracts) to show it below, or name the `stack` layout to keep the order. |
| `broken-style` | `warning` | A CSS file in the deck's directory has a mistake that makes browsers skip a declaration or a rule: a missing colon, semicolon, bracket or quotation mark, or a note that starts with `//`. |
| `heavy-image` | `warning` | An image file is larger than 2 MB. The first step that shows the image reports it. |
| `reserved-area` | `warning` | Content overlaps a reserved screen area. |
| `broken-link` | `warning` | A link such as `[Details](#details)` names a slide that is not in the deck, or a link such as `[Handout](handout.pdf)` names a file next to the deck. Suada does not publish that file. |
| `numbered-link` | `warning` | A link such as `[Plan](#slide-3)` uses the number of a slide, because its heading has no letters `a` to `z` or digits. The link names another slide after you add or move slides. Set `key` on the slide. |
| `visible-note` | `warning` | A paragraph starts with `Note:`, `Notes:`, `???` or `^`. Other tools hide such text as speaker notes, but Suada shows it. A comment inside a sentence without its `-->` also stays visible. |
| `visible-markup` | `warning` | The slide shows syntax for another tool, such as `--`, `. . .` or `::right::` on its own line, `[fit]`, `{.center}` or `{{< video a.mp4 >}}`, an image that Markdown does not read, such as `![Chart](my chart.png)` or `![Chart](chart.png) {width=50%}`, or a small mistake, such as `##Heading`, `** bold **`, `[Site] (https://example.com)`, a table without a row such as `\| --- \| --- \|`, a formula between `\[` and `\]`, or lines such as `・Item` or `1.Item`, which Markdown puts into one line. |
| `ignored-directive` | `warning` | A comment holds a setting for another tool, such as `<!-- _class: lead -->` or `<!-- .slide: ... -->`. Suada treats it as a speaker note. The rule also reports a `---` right below text, which makes a heading of that text and starts no slide. |
| `replaced-styles` | `warning` | The deck uses a built-in layout, but its own CSS replaces the built-in styles and has no rule for `.suada-slide`. |

## Validate a project

Run `check` for each edition. Suada validates edition-specific settings when you select that edition. Run `lint` to validate rule names and severities and inspect the rendered steps. Browser checks and handout export require Chrome or Chromium and Ferrum.

```sh
suada check deck.md --edition stage
suada check deck.md --edition web
suada lint deck.md --edition web
suada preflight deck.md --edition stage --screen 1280x720 --reserve-bottom 60
suada build deck.md --edition web --reader -o dist/web
```

The example reserves the bottom 60 screen pixels. Expect `reserved-area` warnings where the sample footer overlaps that strip. Move the footer up if that area will be obscured at the venue. Lint and preflight return status 1 for error findings. Warnings alone allow success. See [inspection](inspection.md#preflight-and-offline-checks) for screen measurements and offline checks.

If the project defines editions, `publish` requires a public one. Review the [public build](editions.md#inspect-and-hand-off-a-public-build), including shared assets and excerpts, before publishing.
