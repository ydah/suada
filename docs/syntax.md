# Suada syntax reference

A deck is a UTF-8 Markdown file. Its first section can be YAML frontmatter. The rest contains slides, steps, and standalone speaker notes. The [quick start](../README.md#start-a-talk) shows how to open a deck.

See the [component examples](components.md) for working slides with tables, code, math, media and custom templates.

For multi-file projects see [chapters and editions](editions.md#select-the-content-first). To quote external code or generate a sequence of steps, see [sources and traces](sources.md).

## Deck settings

Frontmatter starts and ends with a line containing `---`. The opening delimiter must be the first line. The settings form a flat YAML mapping with one scalar value per key.

| Key | Value | Default |
| --- | --- | --- |
| `title` | The deck title for the browser tab, link previews, PowerPoint properties and `data-bind="deck-title"`. | The first heading. |
| `author` | The author for the published page, PowerPoint properties and `data-bind="author"`. | Empty. |
| `description` | A summary for search engines, link previews and PowerPoint properties. | Link previews use the text of the first slide. |
| `footer` | Text at the bottom left of every slide. Style it with `.suada-footer`. | Empty. |
| `logo` | The path of an image to show at the bottom left of every slide, before the footer text. To change its size, set `height` on `.suada-logo`. | Empty. |
| `page_numbers` | `true` shows the page number at the bottom right of every slide. `total` adds the number of slides, as in `3 / 20`. Style it with `.suada-page-number`. | `false`. |
| `progress` | `true` shows a line at the bottom of every slide that grows with the page number. Style it with `.suada-progress`. | `false`. |
| `layouts` | An HTML file or a directory of HTML files, inside the deck or selected theme. | The `layouts/` directory next to the deck, or the built-in layout when the directory is absent. |
| `css` | A CSS file or a directory of CSS files, inside the deck or selected theme. | The `css/` directory next to the deck, or the built-in stylesheet when the directory is absent. To add rules to the built-in look, also set `theme: light`. |
| `theme` | A bundled theme (`light`, `dark`, `talk`) or the suffix of an installed `suada-theme-NAME` gem. | The built-in layout and CSS when the deck supplies none. |
| `aspect_ratio` | `16:9`, `4:3`, `9:16`, `1:1`, or `a4`. | `16:9`. |
| `canvas` | Explicit `WIDTHxHEIGHT` in pixels. Takes precedence over `aspect_ratio`. | The dimensions of `aspect_ratio`. |
| `lang` | A language tag such as `ja` or `en-GB`. With `ja`, the presenter view and the controls and headings of the published pages and handouts are in Japanese. | `ja` if the deck and its chapters are mostly in Japanese, otherwise `en`. |
| `breaks` | `true` renders soft line breaks as HTML line breaks. Otherwise a line break becomes a space, or nothing between two Chinese or Japanese characters. | `false`. |
| `notes` | `legacy` combines notes as plain text. `step` renders Markdown notes for each step. | `legacy`. |
| `dispatch` | `strict` requires a unique match. `ranked` uses layout priorities and slot use. | `strict`. |
| `date` | An ISO calendar date such as `2026-12-05` for `data-bind="date"`. | Empty. |
| `syntax_version` | `1` identifies a deck whose mark ranges already count graphemes. | Unversioned. |
| `plugins` | Space-separated plugin names. See the [plugin API](api.md#experimental-plugins). | Empty. |
| `trusted_html` | Selected plugins allowed to return raw HTML, which Suada sanitizes. | Empty. |
| `time` | Planned duration in whole minutes or a duration such as `1h30m` or `45s`. | The sum of timed sections when present. |
| `transition` | The default entrance transition for a slide. One of `cut`, `fade`, or `morph`. | `cut`. |

## Slides and steps

A top-level Markdown thematic break starts a new slide. Use `---` on its own line with blank lines around it. A Setext underline stays part of its heading. Top-level slide content supports headings, paragraphs, lists, block quotes, [alerts](#alerts), tables, code blocks, standalone images and media, and footnotes. Raw HTML is unsupported in deck Markdown.

Use one standalone HTML comment containing a JSON object to configure a slide. Put the comment in the first step, outside slot and callout groups.

| Key | Value |
| --- | --- |
| `key` | A unique slide key made of lowercase ASCII letters, digits, and hyphens. Suada otherwise derives a key from the first heading or uses `slide-N`. When headings give the same key, later slides get a number, such as `demo-2`. Set a key on slides that you link to. |
| `layout` | The name of an HTML layout file without its extension. |
| `transition` | The entrance transition for the first step. Overrides the deck setting. |
| `section` and `time` | A section name and its planned duration. Put them on the first slide of each section. If the deck has sections, its first slide must start one. Omit `time` from every section if you do not plan durations. Otherwise every section needs one, and the durations must equal `time` in frontmatter when it is set. Sections divide the slide overview, the PDF bookmarks and the slides in PowerPoint. The [agenda](standard-components.md#agenda) lists them. |
| `background` | A local image path or a color such as `#1e2761` or `navy`. Suada centers an image and scales it to cover every step on the slide. On a color, the text turns white or dark, whichever is easier to read, and code gets a plate. |
| `dim` | `true` darkens the `background` image and turns the text white, so that you can read it on any photo. |
| `skip` | `true` skips the slide during presentation. The slide stays in the build. |
| `draft` | `true` omits the slide from the build. A draft cannot start a section or also have `skip: true`. |
| `reveal` | `true` shows list items [one at a time](#lists-one-item-at-a-time). |
| `footer` | `false` hides the footer, logo, page number and progress line on this slide, such as a title slide. |
| `font_size` | The size of the text on the slide in pixels, such as `26`. Tables and code shrink with it. The heading keeps its size. The default is 32, or 44 with the `talk` theme. |
| `widths` | The shares of the columns in the `columns` layout, such as `2:1`. |
| `variant` | A name that styles a particular slide variant. Matches `data-variant` on the slide section. |

An ordinary standalone HTML comment is a private speaker note. In the default `legacy` mode, the presenter sees all notes on the slide as plain text. If a note follows a step separator, Suada's presenter shows how to opt in to step notes or keep the current behavior.

Set `notes: step` in frontmatter to keep the first step's notes visible throughout the slide and highlight the notes for the current step. Use Markdown for emphasis, lists, and links. Suada leaves raw HTML out of rendered notes and displays image descriptions as text. The static distribution contains no note text.

A line beginning with `+++` introduces the next step of the slide. A slide can have up to 200 steps.

| Step attribute | Effect |
| --- | --- |
| `carry` | Keeps slot content from the preceding step until the current step replaces that slot. Without `carry`, each step supplies its own content. |
| `layout=name` | Uses a named layout for this step. Overrides the slide layout. |
| `transition=morph`, `transition=fade`, or `transition=cut` | Sets the transition into this step. Later steps default to `morph`. |
| `auto=800` | Advances to this step after 800 milliseconds on the preceding step. Accepts whole milliseconds from 0 through 60,000. |
| `stagger=60` | Adds 60 milliseconds to the entry delay for each successive arriving element. |

The following is the complete [steps fixture](../spec/fixtures/decks/steps/deck.md). The two steps have addresses `#sum` and `#sum/2`.

```markdown
<!-- {"key":"sum"} -->
# Add two terms

- Start with 2.

+++ {carry}

- Start with 2.
- Add 3.
```

### Lists, one item at a time

Set `reveal` to `true` to show each top-level list item in its own step, without writing `+++` between them.

```markdown
<!-- {"reveal":true} -->
# Plan

- Measure the current speed
- Remove the slowest query
- Measure again
```

The first item appears with the heading. Nested items appear with their parent. Text that follows the list in the same slot appears with the last item. Code, images and other slots are visible from the start. With several lists, each one starts when the list before it is complete. The items count as steps, so `#plan/3` links to the third one, and a callout appears with the last item.

### Code, one part at a time

Separate line ranges with `|` to walk through the same code in steps, without repeating it.

````markdown
# Reading a file

```ruby {focus=1|2-3|all}
File.open("log.txt") do |file|
  first = file.gets
  puts first
end
```
````

Each step highlights its lines and dims the others. `all` highlights every line. End with `all` if you also share the slides, because PDFs, handouts and the reading version show the last step. With `reveal`, each list item appears together with the next range, so you can explain the code line by line. Several code blocks on a slide change together. Code inside a list, a quote or a component cannot use `|`.

## Definition lists

Start the line after a term with a colon and a space to explain the term.

```markdown
Latency
: Time until the first byte

Throughput
: Requests per second
```

A term can have several definitions, each on a line that starts with a colon. With `reveal`, each term appears together with its definitions. Restyle the list in your CSS with the `dl`, `dt` and `dd` selectors.

## Highlights

Put `==` on both sides of a phrase to highlight it, or `~~` to cross it out. A single `~` is an ordinary sign, as in `10~20`, and so is `==` between letters or digits, as in `a==1`.

```markdown
Ship the ==smallest== change first.
```

The phrase becomes a `mark` element. Restyle it in your CSS with a `mark` selector.

## Inline HTML

These HTML tags work without attributes: `<br>` starts a new line, also in headings and table cells, `<kbd>`, `<sub>` and `<sup>` mark keys, subscripts and superscripts, and `<ruby>` with `<rt>` puts a reading above a word.

```markdown
# A long title<br>on two lines

Press <kbd>Esc</kbd> to add H<sub>2</sub>O.

<ruby>漢字<rt>かんじ</rt></ruby>
```

Where only the text remains, such as in search and in an editable PowerPoint file, the reading follows the word in brackets: 漢字（かんじ）.

Suada rejects all other HTML in slides.

## Alerts

Start a block quote with `[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]` or `[!CAUTION]` to show it as a colored box. Text after the marker replaces the default title. A deck with `lang: ja` has Japanese default titles.

```markdown
> [!WARNING] Before you start
> Back up the database.
```

An alert goes wherever a block quote is accepted. Your CSS can restyle it through the `markdown-alert`, `markdown-alert-warning` and `markdown-alert-title` classes. Set `--alert` to change the accent color.

## Layout contracts

A layout file has a single root `<section>`. Each `<slot>` declares a unique `name`, an `accepts` value, and an `arity`. Slot names use lowercase ASCII letters, digits, and hyphens. Slots cannot nest.

Layout templates and partials contain passive HTML. Keep scripts, event handlers and embedded browsing contexts out of them. Use the browser plugin API for interactive behavior.

| `accepts` | Content |
| --- | --- |
| `inline` | The inline contents of a Markdown heading. |
| `blocks` | Headings, paragraphs, lists, block quotes, tables, and components. |
| `list` | Lists. |
| `code` | Code blocks. |
| `image` | Standalone images. |
| `table` | Markdown tables. |
| `quote` | Block quotes. |
| `component` | Typed component instances. |
| `media` | Local video or audio. |
| `text` | Reserved. Accepts no content. |

| `arity` | Number of items |
| --- | --- |
| `1` | Exactly one. |
| `0..1` | Zero or one. |
| `1..*` | One or more. |
| `0..*` | Any number. |
| `2` or `2..4` | An exact count or inclusive range up to 99. |

Suada sends the shallowest heading to `title`, code blocks to `code`, and other blocks to `body`. A standalone image goes to the layout's only image slot. Use an explicit group when the layout has several image slots. Supported files are PNG, JPEG, GIF, WebP, and SVG. Images must stay inside the deck directory. An SVG needs a `viewBox`, or a positive width and height in a unit such as pixels. Without a width and height, it fills the space for the image.

The layout sets the order on the slide, not the Markdown. The built-in layouts for one column show the text first, then the code, then the images. Text that you write after a code block still appears above it. To put text below the code or the image, use the `below` slot:

````markdown
```ruby
puts 1 + 2
```

::: {slot=below}
The code above prints 3.
:::
````

A deck with its own `layouts/` directory, such as one from `suada new`, needs this slot in its layout file.

If text, code and images take turns, name the `stack` layout. It shows everything in the order of the Markdown, and images shrink to fit. The heading is optional. A file `layouts/stack.html` in the deck replaces this layout.

````markdown
<!-- {"layout":"stack"} -->
# Install Git

Check whether you have it:

```sh
git --version
```

If not, install it:

```sh
brew install git
```
````

The content is one slot, so a step after `+++ {carry}` keeps the heading and replaces the rest. In your own layout, a slot named `content` receives everything that has no slot of its own, on slides that name the layout.

Use `![Diagram](images/model.png){width=40% fit=contain}` to size a standalone image. Both `width` and `height` accept a nonnegative percentage or pixel length, such as `40%` or `320px`. The `fit` values are `contain`, `cover`, `fill`, `none`, and `scale-down`. An image keeps its proportions unless you set both `width` and `height` or another `fit`. In the default layout, images and videos shrink to fit the height left below the text, and a percentage `height` is relative to that space.

Write several images in one paragraph to place them side by side in the image slot. Wrap an image in a link to open an address when it is clicked, and put its attributes after the link.

```markdown
![Before](images/before.png) ![After](images/after.png)

[![Dashboard](images/dashboard.png)](https://example.com/dashboard){width=60%}
```

To show a caption or a source below an image, a video or an audio player, write it in quotes after the file name. The image or video shrinks to leave room for it. The caption is plain text. An image inside a line of text shows no caption.

```markdown
![Rainfall rises every June](images/rain.png "Source: city survey, 2026"){width=70%}
```

An image also works inside text, headings, lists and tables, where it stays in the line. Set its size in pixels, as in `Press ![Save](images/save.png){height=32px} to finish.` Video and audio still need their own paragraph.

A standalone `![Demo](video/demo.mp4)` or `![Narration](audio/talk.mp3)` goes to the `media` slot. Suada uses the description as the accessible name and shows native playback controls. Video accepts MP4, WebM and OGV. Audio accepts MP3, M4A, OGG and WAV. Like images, media and slide backgrounds must be local files inside the deck directory and are copied into the distribution.

Add `{play}` to start playback when the audience or preview opens that step. Moving to another step stops playback. The browser may require a gesture before it plays sound. Presenter previews and thumbnails do not start playback.

Use `![The stack now holds E](demo.mp4){captions=ja.vtt lang=ja poster=result.png}` to supply a local UTF-8 WebVTT caption track and a still image. These attributes work for audio too. The language tag is optional. Tab to the captions button and press Enter to toggle captions. Static exports show the description and the poster when supplied. In [stage mode](stage.md), press M to pause media and show the fallback. Check that the description conveys the result even without sound or animation.

Enclose inline math in `$…$` and display math in `$$…$$`. Suada renders native MathML at build time. Use letters, numbers, Unicode math symbols, balanced parentheses or brackets, and braces to group terms. Use `^` and `_` for scripts and `'` for primes. The table lists the supported LaTeX commands. Escape a literal dollar as `\$` or put it in a code span.

| Purpose | Commands |
| --- | --- |
| Fractions and roots | `\frac`, `\dfrac`, `\tfrac`, `\cfrac`, `{a \over b}`, `\binom`, `{n \choose k}`, `\sqrt{x}`, `\sqrt[3]{x}` |
| Sums, integrals and limits | `\sum`, `\prod`, `\int`, `\oint`, `\bigcup`, `\lim`, `\max`, `\min`, `\argmax` and similar. Add `\limits` or `\nolimits` to move the scripts, and use `\substack{a \\ b}` to stack them. |
| Functions | `\sin`, `\cos`, `\log`, `\ln`, `\exp`, `\det` and similar, or `\operatorname{name}`. `\operatorname*{name}` places its script below. |
| Text and letter styles | `\text`, `\mathrm`, `\mathbf`, `\boldsymbol`, `\bm`, `\mathbb`, `\mathcal`, `\mathfrak`, `\mathsf`, `\mathtt`, `\textbf`, `\textit`, `\rm`, `\bf`, `\LaTeX` |
| Colors | `\textcolor{red}{x}` colors one term and `\color{#c00}` the rest of its group. Use a hex color or a CSS color name such as `navy`. |
| Accents and braces | `\hat`, `\bar`, `\vec`, `\tilde`, `\dot`, `\overline`, `\underline`, `\widehat`, `\underbrace`, `\overbrace`, `\underset`, `\overset`, `\boxed`, `\cancel` |
| Delimiters | `\left`, `\middle` and `\right` grow with the content. `\big`, `\Big`, `\bigg` and `\Bigg` set a size. |
| Sizes | `\small`, `\large`, `\Large`, `\huge` and similar change the rest of the group. |
| Environments | `aligned`, `align`, `gathered`, `equation`, `cases`, `dcases`, `rcases`, `matrix`, `pmatrix`, `bmatrix`, `vmatrix`, `array`. Write `\begin{array}{c\|c}` and `\hline` to draw lines. |
| Numbers | `\tag{1}` writes (1) after the formula. Suada does not number formulas and leaves out `\label` and `\nonumber`. |
| Symbols | Greek letters, relations such as `\leq` and `\approx`, arrows such as `\Rightarrow` and `\xrightarrow{f}`, sets such as `\in` and `\cup`, and dots such as `\cdots` |
| Spaces | `\,`, `\;`, `\quad`, `\qquad`, `\hspace{1em}`, `\phantom{x}` |

A display formula can also be a code fence with the language `math`.

````markdown
```math
\begin{aligned}
(a+b)^2 &= a^2 + 2ab \\
        &+ b^2
\end{aligned}
```
````

During a morph, formulas in corresponding positions share motion keys for their letters, numbers, and operators. For example, change `$$(a+b)^2$$` to `$$a^2+2ab+b^2$$` after a `+++` separator. The original letters move to the bases of the two powers as the middle product appears.

Write a footnote reference as `Claim[^source]` and its definition as `[^source]: Citation text.` on the same slide. Definitions can follow a slot group or a later step. Each step shows the definitions it references, with links in both directions. The link back appears when a reader follows the reference or points at the footnote. Use `<slot name="footnotes" accepts="list" arity="0..1"></slot>` in a custom layout. The built-in layout includes optional image, media and footnotes slots.

The built-in layout needs a heading. For a slide that shows only a picture, code or a short text, name the `untitled` layout. It centers the content and accepts any number of code blocks. Suada uses it only on slides that name it, and a file `layouts/untitled.html` in the deck replaces it.

```markdown
<!-- {"layout":"untitled"} -->
![Architecture](images/architecture.png)
```

For a cover, a section divider, a closing slide or one large number, name the `center` layout. It centers the heading and everything below it. The heading is optional. A file `layouts/center.html` in the deck replaces this layout.

```markdown
<!-- {"layout":"center","footer":false} -->
# How we made search ten times faster

Engineering meetup, December 2026
```

To put content side by side, name the `columns` layout and fill its `left` and `right` slots. Each side accepts text, lists, tables, code, images and media, and images shrink to fit. The heading is optional. A file `layouts/columns.html` in the deck replaces this layout.

```markdown
<!-- {"layout":"columns"} -->
# Results

::: {slot=left}
- Sales are on plan
- Costs fell
:::

::: {slot=right}
![Sales by month](images/sales.png)
:::
```

For three columns, also fill the `middle` slot. Text keeps its size, so use short lines.

The columns have the same width. To make the left one twice as wide as the right one, write `<!-- {"layout":"columns","widths":"2:1"} -->`. Three columns need three numbers, such as `1:2:1`. In your own `layouts/columns.html`, read the widths from `var(--suada-widths)` in `grid-template-columns`.

Use `::: {slot=name}` and a closing `:::` to assign blocks to a slot. An empty slot group clears carried content if the slot accepts zero items. Groups stay within one step. Only a component can open inside a slot group or another component.

Separate accepted types with spaces, as in `accepts="table quote"`. The step layout takes precedence over the slide layout. When neither is specified, `strict` requires a single match. `ranked` prefers higher `data-priority` on the layout root, fewer empty slots, then fewer declared slots. On a tie, set a priority or choose a layout explicitly. View the choices for a step with `suada layouts DECK --explain KEY/STEP`. Compare dispatch decisions before and after changing a layout with `suada layouts DECK --snapshot` and `suada layouts DECK --diff`.

To insert a computed value, add `data-bind` to a leaf element outside the slots. Valid bindings are `page`, `total`, `section`, `title`, `deck-title`, `author`, and `date`. To reuse markup in layout files, use `<suada-include src="partials/footer.html"></suada-include>` with a path relative to the containing HTML file.

The [steps fixture layout](../spec/fixtures/decks/steps/layouts/basic.html) uses `title` and `body` slots. The [motion fixture](../spec/fixtures/decks/motion/deck.md) uses custom code slots and layout changes.

## Typed components

Use `::: {use=NAME}` to insert a [standard component](standard-components.md). In `pipeline`, `steps`, `chain`, `layers` and `branch`, set `active` to highlight an item by label, motion key or position. In `matrix`, `anatomy`, `sequence` and `waterfall`, `active` selects a data row by position. Positions start at 1. See [data structures](structures.md) for node and step selection.

Use `variant` and `style` to choose the geometry and appearance of [arrows and shapes](diagrams.md), and `variant` to choose the direction of a [flowchart](standard-components.md#flowchart) or a [tree](structures.md#tree) or to draw [stacked bars](standard-components.md#stacked-bars). A local template with the same name takes precedence and accepts only `use` and `k`.

A custom component lives in `components/NAME.html` beside the deck. Its template declares the same slot contracts as a layout. For example, save this template as `components/card.html`.

```html
<template data-component="card">
  <article class="card">
    <h3><slot name="title" accepts="inline" arity="1"></slot></h3>
    <slot name="body" accepts="blocks" arity="0..*"></slot>
  </article>
</template>
```

```markdown
::: {use=card k=fast}
### Fast feedback
The preview updates on save.
:::
```

The shallowest heading fills the card’s title. The paragraph fills its body. The complete card counts as one item in its parent slot. A component can contain other components, up to three levels deep. An optional `k` identifies the entire instance during motion. Keys inside it share the step’s key namespace.

Use passive HTML elements to structure the template. Style them with classes in the deck’s CSS. Common attributes include `class`, `id`, `role`, `lang`, `dir`, `title`, `data-k`, and `aria-*`. Place images and links in Markdown slots.

## Motion attributes

Attribute groups use braces and spaces between attributes. A flag has no value. Quote a value with single or double quotes when it contains spaces. Keys and tones use lowercase ASCII letters, digits, and hyphens.

Use `[text]{k=name}` to identify an inline span across steps. An explicit key must be unique in the step. Wrap an entire Markdown link as `[[label](url)]{k=name}`. Layout elements can declare a key with `data-k` outside slots. During a `morph`, matching keys move between positions. Suada also matches unchanged blocks such as paragraphs and list items. A direct link or reduced-motion preference displays the final state immediately.

| Inline span attribute | Effect |
| --- | --- |
| `k=name` | Gives a span a key. |
| `from=name` | Starts a span at a named element in an earlier state. |
| `in=fade`, `in=rise`, `in=draw`, or `in=none` | Sets the entrance style. |
| `out=fade`, `out=sink`, or `out=none` | Sets the exit style. |
| `morph=text` | Moves surviving graphemes when a keyed span's text changes. |
| `delay=200` | Delays the entrance by 200 milliseconds. Accepts whole milliseconds from 0 through 5,000. |
| `mark=a` | Highlights a span with tone `a`. |
| `wipe` | Draws the highlight across the span. Requires `mark`. |

A code fence can declare a language followed by an attribute group. The language is a Rouge name such as `ruby`, a file extension such as `kt`, or another common name such as `mysql`. The languages `csv` and `tsv` [make a table](sources.md#make-a-table-from-csv), and `math` makes a formula. Fences also accept `k`, `in`, and `delay`. Attributes have no effect on a fence inside a list or block quote.

| Code fence attribute | Effect |
| --- | --- |
| `glyphs` | Gives each grapheme cluster an identity for code motion. |
| `from=name` | Uses the named source element for code motion. Requires `glyphs`. |
| `flow` | Traces replacement glyphs back to the source block. Requires `glyphs`. |
| `mark-a='11 + 5'` | Marks a unique literal substring in tone `a`. Requires `glyphs`. |
| `mark-a='2:1-4'` | Marks an inclusive range on line 2. Lines and columns start at 1. Columns count grapheme clusters. Separate multiple ranges with spaces. |
| `wipe=a` | Draws the highlight for tone `a`. For multiple tones, quote a space-separated list. Each tone needs a corresponding `mark-TONE` attribute. |
| `title="app.rb"` | Shows a file name or another short label above the code. Restyle it through the `suada-code-title` class. A file name after the language, as in `ruby:app.rb`, does the same. |
| `lines` | Displays source line numbers. |
| `focus=2-3` | Emphasizes the given line or inclusive range. Separate multiple ranges with commas, as in `focus=1,3-4`. Separate steps with `\|` to [walk through the code](#code-one-part-at-a-time). |
| `diff` | Marks lines beginning with `+` or `-` as additions or deletions. |

A callout is one Markdown paragraph inside `::: {call=target}` and a closing `:::`. Targets must have explicit keys in the current step. Quote a space-separated list to target multiple elements. Use `tone=b` to choose a tone and `below` to place the callout below its targets.

The [motion fixture](../spec/fixtures/decks/motion/deck.md) includes `marker`, `callout`, and `derive` slides. See the [motion catalog](motion-catalog.md) for their expected behavior.

## Themes and fonts

`suada new demo --theme talk` creates a deck with larger text and editable copies of the layout and CSS. Use `light` for the standard palette or `dark` for a dark background with light syntax highlighting.

For `theme: paper`, install `suada-theme-paper` in the bundle that runs Suada. Put HTML files in the gem’s top-level `layouts/`, stylesheets in `css/`, and WOFF, WOFF2, TTF, or OTF files in `fonts/`. A deck file replaces the theme file of the same name. Put a later-sorting CSS file such as `zz-local.css` in the deck to add overrides. Theme discovery reads the gem’s files without requiring its Ruby library.

Reference a packaged font in `@font-face`, for example `src: url("../fonts/body.woff2") format("woff2")`. Suada copies the selected font to a content-hashed path in the distribution and rewrites the URL. A missing local font produces a diagnostic at its stylesheet line.

Set these CSS custom properties on `.suada-slide` to customize an official theme.

| Property | Effect |
| --- | --- |
| `--suada-background`, `--suada-foreground` | Slide background and text colors. |
| `--suada-mark-a`, `--suada-mark-b` | Marker colors for tones `a` and `b`. |
| `--suada-plate`, `--suada-plate-border` | Background and border colors of the plate behind `glyphs` code. |
| `--suada-font-size`, `--suada-heading-size` | Body and heading sizes. |
| `--suada-padding` | Slide padding, using CSS padding syntax. |
| `--suada-morph-duration`, `--suada-morph-easing` | Duration and easing for matched elements. |
| `--suada-exit-duration`, `--suada-enter-duration`, `--suada-enter-lag` | Exit duration, entrance duration, and entrance delay. |

## CSS selectors

Suada combines CSS files in filename order. It checks references to slide keys, step numbers, slot names, explicit element keys, page variants, and tones. Checks follow nested rules, conditional groups such as `@container`, cascade layers, and selector lists inside `:is()` or `:where()`.

| Selector | Target |
| --- | --- |
| `[data-slide-key="eclipse"]` | The step sections of a named slide. |
| `[data-step="2"]` | The second step. Add a slide selector to limit it to one slide. |
| `.slot-title` | A rendered title slot. |
| `[data-k="target"]` | An explicitly keyed element. Auto-generated keys are unavailable to CSS. |
| `[data-variant="dark"]` | A slide with a matching `variant` page setting. |
| `.suada-mark[data-tone="a"]` | A marker of tone `a`. |
| `.suada-call[data-tone="b"]` | A callout of tone `b`. |
| `.suada-plate` | A code plate behind moving text. |

Set `--suada-morph-duration` or `--suada-enter-lag` on a slide to adjust its timing. The [eclipse stylesheet](../site/eclipse/css/eclipse.css) styles the steps of a single slide.

## Diagnostics

Build and inspection errors exit with status 1. Warning-only lint and preflight results exit with status 0. Invalid options exit with 2. Unexpected errors exit with 3. A publisher returns the delegated deployment's exit status after the distribution passes validation.

`suada build DECK --format json` writes a versioned diagnostic object to standard error on a build failure. Each diagnostic has an `SU` code with four digits, the message, a source span when available, and a hint for correcting the error. The default `human` format prints a source location and a hint. See the [JSON diagnostic schema](../lib/suada/schemas/diagnostics.json).

Use `suada check DECK --format sarif` for a SARIF file or `--format github` for workflow annotations. Run `suada explain SU0210` to read the cause and correction for a code. Use `suada migrate DECK --dry-run` to preview mark migration, and add `--notes step` to opt in to step notes during migration.
