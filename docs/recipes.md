# Recipes

## Rehearse with the actual screen size

`suada preflight deck.md --screen 1920x1080` checks the deck against the venue display. Install Chrome or Chromium and the `ferrum` gem for rendering checks. `suada doctor` reports which optional tools are available.

## Show private notes for each step

Set `notes: step` in frontmatter. Place a standalone HTML comment after a `+++` separator for the notes that apply to that step. Comments in the first step stay visible throughout the slide. Open the deck with `suada present` to see the rendered notes. See [slides and steps](syntax.md#slides-and-steps).

## Control a talk from a phone

Run `suada present deck.md --remote` on the presenting computer. Scan the controller QR code printed in the terminal with a device on the same LAN. Send the audience the viewer link. The controller and viewer have separate links. Keep the presenter link on the presenting computer.

## Export for sharing or printing

```sh
suada build deck.md --single-file talk.html
suada export pdf deck.md -o slides.pdf
suada export handout deck.md -o handout.html
suada export png deck.md -o images --steps all
suada export video deck.md -o talk.mp4 --fps 30 --hold 1.5s
```

For a project with multiple editions, [select the public edition](editions.md#select-the-content-first) explicitly. Use `--notes` only for private PDF, handout or PowerPoint files that need speaker notes. Install the `rubyzip` gem for PowerPoint and FFmpeg for video or GIF output. Serve the output of `suada build` over HTTP, or open a single HTML file directly.

## Show errors in a pull request

Run the check in a GitHub Actions job after checkout and Ruby setup.

```yaml
- run: bundle exec suada check slides/deck.md --format github
```

Build errors return status 1. Warnings alone leave lint and preflight at status 0. `--format sarif` produces a report for SARIF tools.

## Add a logo, a background photo and a source

```markdown
---
logo: images/logo.svg
footer: Example Inc.
---

<!-- {"background":"images/city.jpg","dim":true,"footer":false} -->
# City report

---

# Rainfall

![Rainfall by month](images/rain.png "Source: city survey, 2026")
```

`logo` and `footer` appear on every slide except those with `"footer":false`. `"dim":true` darkens the photo and turns the text white. The words in quotes after the file name become a caption below the image.

## Write a deck in Japanese

A deck that is mostly in Japanese needs no `lang` setting. Suada then shows the presenter view and the controls of the published pages in Japanese. To choose the language yourself, set [`lang`](syntax.md#deck-settings).

Long headings break between phrases in browsers that support it. To break paragraphs and lists the same way, set `theme: light` and add this rule to `css/japanese.css` next to the deck:

```css
.suada-slide :is(p, li) { word-break: auto-phrase; }
```

This keeps most numbers next to their units, as in 1,234,567円. Lines can become shorter, so run `suada lint` afterwards to find text that no longer fits. Leave tables out of the rule, because it can make them wider than the slide.

## Move a deck from Marp

```sh
suada migrate talk.md --from marp -o deck.md
suada check deck.md
suada lint deck.md
```

The first command converts these parts:

| Marp | Suada |
| --- | --- |
| `paginate`, `size` and the built-in themes | `page_numbers`, `aspect_ratio` and `theme: light` or `theme: dark` |
| The text of `header` and `footer` | `footer`, without Markdown |
| An image in `header` or `footer` | `logo` |
| `class: lead` | The `center` layout |
| `class: invert` | `theme: dark` for the deck, or a dark `background` for one slide |
| `<style scoped>` that sets the `font-size` of `section` in pixels | The `font_size` setting |
| `![bg](photo.jpg)`, `backgroundImage` and a `backgroundColor` such as `#1e2761` or `navy` | The `background` setting |
| `![bg brightness:.5](photo.jpg)`, or any value below 1 | `"dim":true` next to `background` |
| `![bg left](photo.jpg)` and `![bg right:40%](photo.jpg)` | The `columns` layout, with `widths` for a size in percent |
| `![w:300 Chart](chart.png)` | `![Chart](chart.png){width=300px}` |
| A list that starts with `*` | `"reveal":true` |
| Text after the last code block or image | The `below` slot |
| Text, code and images in any other order | The `stack` layout |
| Two `<div>` elements in one with a class or style such as `columns`, `grid` or `flex` | The `columns` layout |
| Other HTML that Markdown can express, such as `<br>`, `<b>`, `<img>` and simple tables | Markdown |
| `headingDivider` in the frontmatter | `---` before each of these headings |
| `<!-- fit -->` in a heading | The heading without it |

Settings in a comment at the start of the deck, such as `<!-- size: 4:3 -->`, are converted as well. CSS, themes, other classes, settings that Suada does not have, and other filters on a background, such as `blur` and `opacity`, are left out. Everything else stays as you wrote it. `suada check` shows the lines that need a change, such as other HTML and images from the Web. Add `--download` to the first command to save those images next to the deck. `suada lint` shows comments such as `_color` that have no effect. Look at each slide as well: a heading that comes after the image moves above it. Put your colors and fonts in a [CSS file](syntax.md#css-selectors).

## Move a deck from Slidev

Write the new deck next to `slides.md`, so that it finds the images.

```sh
suada migrate slides.md --from slidev -o deck.md
suada check deck.md
suada lint deck.md
```

The first command converts these parts:

| Slidev | Suada |
| --- | --- |
| `title`, `author`, `colorSchema: dark`, `aspectRatio` and `transition: fade` | The same settings of the deck, with `theme: dark` or `theme: light` |
| `cover`, `center`, `section`, `statement`, `fact`, `quote` and `end` layouts | The `center` layout |
| `two-cols` and `::right::`, `image-left` and `image-right` | The `columns` layout |
| `layout: image`, layouts of a theme such as `intro-image`, and `background` | The `background` setting, with `"dim":true` on a cover |
| `hide: true` and `routeAlias` | `"draft":true` and `key` |
| `src: ./pages/intro.md#2-4` | The slides of that file |
| `<v-clicks>` around a list | `"reveal":true` |
| `<v-click>` and `v-click` on a block | One step for each click, in the order that `at`, a number or a range gives |
| `{2-3\|5\|all}`, `[app.ts]` and `{lines:true}` after the language of a code block | `focus`, `title` and `lines`, with each range at its click |
| `<<< @/snippets/app.ts` | A code block with `src` |
| `<v-switch>` | One step for each click, with the template for that click |
| `md magic-move` | One step for each code block, with a key that animates the change |
| A Mermaid `graph` or `flowchart` with boxes, arrows, labels and subgraphs | A [flowchart](standard-components.md#flowchart) |
| A Mermaid `sequenceDiagram` with messages and notes | A [sequence](standard-components.md#sequence), with the notes below it |
| A Mermaid `mindmap` | A [tree](structures.md#tree) |
| A Mermaid `stateDiagram` or `pie` | A [flowchart](standard-components.md#flowchart) or [breakdown](standard-components.md#breakdown) |
| `<QRCode data="https://example.com">` | A `qr` code block, and the [plugin](api.md#experimental-plugins) for it |
| `/photo.png` | `public/photo.png` |
| `<img>`, `<a>`, `<b>`, `<h1>`, `<li>` and similar tags | Markdown |
| A `<table>` without merged cells | A Markdown table |
| `<Youtube>` and `<Tweet>` | A link |
| `<Toc />` | A list of the headings, without links |
| The comment at the end of a slide | The speaker note |

Other comments, `<div>` and `<span>` tags, icons, arrows, `class` and `<style>` are left out, and so are the settings that have no equivalent. Everything else stays as you wrote it. `suada check` shows the lines that need a change, such as your own Vue components, other Mermaid diagrams, tables with merged cells and images from the Web. Add `--download` to the first command to save those images next to the deck. For a table of contents that follows your changes, use the [agenda](standard-components.md#agenda). Look at each slide as well, because images can have another size. Slidev themes do not work in Suada. Put your colors and fonts in a [CSS file](syntax.md#css-selectors).

## Move a deck from Quarto

This reads a `.qmd` file in the `revealjs` format. Write the new deck next to it, so that it finds the images.

```sh
suada migrate slides.qmd --from quarto -o deck.md
suada check deck.md
suada lint deck.md
```

The first command converts these parts:

| Quarto | Suada |
| --- | --- |
| `title`, `subtitle`, `author` and `date` | A first slide in the `center` layout, and the `title` and `author` settings |
| `footer`, `logo`, `slide-number`, `progress`, `lang`, `transition: fade` and dark themes such as `moon` | `footer`, `logo`, `page_numbers`, `progress`, `lang`, `transition` and `theme: dark` |
| `#` and `##` headings, `---` and `slide-level` | One slide each, with a `#` heading alone in the `center` layout |
| `{.center}`, `{.smaller}`, `{#name}`, `{visibility="hidden"}` | The `center` layout, `font_size`, `key` and `draft` |
| `{background-image="photo.jpg"}` and a `background-color` such as `#1e2761` or `navy` | The `background` setting |
| `::: {.columns}` with two or three columns | The `columns` layout, with `widths` for sizes in percent |
| `. . .`, `::: {.fragment}` and a paragraph such as `![](a.png){.fragment}` | One step each, in the order that `fragment-index` gives |
| `.fade-out` and `.fade-in-then-out` on a fragment | A step without it |
| `{auto-animate="true"}` on two slides in a row | `"transition":"morph"` on the second one |
| `::: {.incremental}` and `incremental: true` | `"reveal":true` |
| `::: {.notes}` | The speaker note |
| `::: {.callout-tip}` and the other callouts | An [alert](syntax.md#alerts) |
| `![Caption](chart.png){width=50% fig-alt="Text"}` | `![Text](chart.png "Caption"){width=50%}` |
| `code-line-numbers="1\|2-3"` and `filename` | `focus` and `title` |
| A code cell with `echo: true`, and a cell for `webr` or `pyodide` | A code block without its output |
| A Mermaid flowchart, state diagram, sequence diagram, mind map or pie chart | The [component](diagrams.md#mermaid) that draws it |
| `H~2~O` and `x^2^` | `H<sub>2</sub>O` and `x<sup>2</sup>` |
| `{{< include part.qmd >}}` and `child: part.qmd` | The slides of that file |

Suada runs no code. Render the deck with Quarto, save the charts that you need as images and add them. Cells without `echo: true` are left out, as Quarto hides them in a presentation. The command prints how many cells had output, and `suada lint` shows shortcodes of extensions. Comments, SCSS themes and other attributes are left out too. Everything else stays as you wrote it, and `suada check` shows the lines that need a change, such as an `<iframe>` with a local page. Add `--download` to the first command to save images from the Web next to the deck.

## Upgrade an older deck

Run `suada migrate deck.md --dry-run` to see how numeric mark ranges change when counted as graphemes. Run `suada migrate deck.md` to apply the result. Include `--notes step` to switch notes explicitly. A second migration preserves ranges already marked with `syntax_version: 1`.
