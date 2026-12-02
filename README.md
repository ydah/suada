<h1 align="center">
  <a href="https://ydah.github.io/suada/"><img src="docs/images/suada-header.svg" width="840" alt="Suada"></a>
</h1>

<p align="center"><strong>Write slides in Markdown, shape them with HTML and CSS, and reveal them one step at a time.</strong></p>

<p align="center">
  <a href="https://rubygems.org/gems/suada"><img src="https://img.shields.io/gem/v/suada.svg?color=243fc0" alt="Gem version"></a>
  <a href="suada.gemspec"><img src="https://img.shields.io/badge/Ruby-3.4%2B-9b2535" alt="Requires Ruby 3.4 or later"></a>
  <a href="https://github.com/ydah/suada/actions/workflows/main.yml"><img src="https://github.com/ydah/suada/actions/workflows/main.yml/badge.svg?branch=main" alt="Ruby CI status on main"></a>
  <a href="LICENSE.txt"><img src="https://img.shields.io/badge/license-MIT-515666" alt="MIT license"></a>
</p>

<p align="center">
  <a href="https://ydah.github.io/suada/">Try the live demo</a> ·
  <a href="#start-a-talk">Quick start</a> ·
  <a href="#write-slides">Slide syntax</a> ·
  <a href="#present-and-distribute">CLI</a> ·
  <a href="#ruby-api">Ruby API</a>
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

<details>
<summary>Deck settings and timed sections</summary>

Set `layouts`, `css`, `aspect_ratio`, `time`, `breaks`, `lang`, and `transition` in YAML frontmatter. A slide's JSON comment can select a `layout`, mark the slide as `skip` during presentation, or omit it from the build with `draft`.

To plan a timed talk, start the first section on slide one and pair each section name with a duration, as in `<!-- {"key":"welcome","section":"Introduction","time":"2m"} -->`. If you set a total deck time, the section durations must add up to it.

</details>

### Animate a change

Use `[text]{k=name}` to track an element as it moves. A matching key moves from its previous position on a `morph` transition. Unchanged paragraphs and list items match automatically.

### Follow a calculation

To follow an edit character by character, add `glyphs` to a code fence. In this example, the result moves out of the expression that produced it.

````markdown
# Add the terms

```text {glyphs k=terms mark-a='3 + 4' wipe=a}
3 + 4
```

+++ {carry}

```text {glyphs k=result from=terms flow}
7
```

::: {call=result tone=b below}
The sum of both terms.
:::
````

The [motion catalog](docs/motion-catalog.md) walks through 12 examples, including changes to a list, code moving between slots, and reduced motion.

<details>
<summary>Transitions, markers, and timing</summary>

- **Transitions.** Choose `morph`, `fade`, or `cut` on a slide or step. Steps morph by default. Slide boundaries cut. Direct links and reduced-motion preferences display the final state immediately.
- **Origins.** Give a new element `from=name` to start it at a named element's previous position. Add `flow` to a code fence to trace replacement characters back to their source.
- **Timing.** A separator such as `+++ {auto=800}` advances to that step after 800 ms. Use `in=rise`, `in=draw`, `in=fade`, or `in=none` for an entrance, and `delay=200` to delay it by 200 ms.
- **Markers.** Select a unique literal with `mark-a='3 + 4'`, a one-based line and column range with `mark-a='2:1-4'`, or prose with `[a phrase]{k=term mark=a wipe}`. Callouts point to named elements in the current step.
- **CSS.** Style `.suada-plate`, `.suada-mark[data-tone="a"]`, and `.suada-call[data-tone="b"]`. Set `--suada-morph-duration` or `--suada-enter-lag` on a slide to change its timing.

</details>

## Check a layout

Each file in `layouts/` defines one slide layout. A slot declares what content it accepts and how many items it holds. This layout requires a title and accepts any number of body blocks.

```html
<section class="suada-slide">
  <h1><slot name="title" accepts="inline" arity="1"></slot></h1>
  <slot name="body" accepts="blocks" arity="0..*"></slot>
</section>
```

From this repository, run `suada layouts site/eclipse/deck.md --explain eclipse` to see which slots each step fills. Use `--explain eclipse/2` to inspect only its second step.

<details>
<summary>Slot types, images, and CSS selectors</summary>

Suada sends the shallowest heading to `title`, code blocks to `code`, and other blocks to `body`. To fill a custom slot such as `left`, wrap the content in `::: {slot=left}` and close it with `:::` on its own line.

Slot types are `inline`, `blocks`, `list`, `code`, `image`, and the reserved `text`. Cardinalities are `1`, `0..1`, `1..*`, and `0..*`. If several layouts fit, select one explicitly on the slide. Standalone Markdown images need an `image` slot. Use a local PNG, JPEG, GIF, WebP, or SVG file and give SVGs explicit dimensions.

Suada combines files in `css/` in filename order and checks slide and slot references. Target one slide with a selector such as `[data-slide-key="eclipse"] .slot-title`. Fenced code blocks with a language name use Rouge syntax highlighting.

</details>

## Present and distribute

| Command | Result |
| --- | --- |
| `suada preview` | Open a live preview on localhost. Add `--no-open` to print the URL without opening a browser. |
| `suada present` | Open the presenter view with notes, agenda, and timer. Launch the synchronized audience window from there. |
| `suada build` | Write a static deck to `dist/`. Use `-o DIR` to choose a directory or `--watch` to rebuild on edits. |
| `suada export pdf -o talk.pdf` | Print the last step of each slide. Add `--steps all` to print every step. |
| `suada lint` | Find slots, markers, and callouts that overflow a slide. |
| `suada publish -- COMMAND [ARG...]` | Check the distribution for private notes and presenter files, then run your deployment command. |

Serve `dist/` over HTTP. Speaker notes stay in the local preview and presenter caches. PDF export and lint require Chrome or Chromium and the `ferrum` gem. Install it with `gem install ferrum`, or add it to your Gemfile when using Bundler.

<details>
<summary>CLI exit codes</summary>

Build errors and layout warnings exit with 1, invalid options with 2, and unexpected errors with 3. Diagnostics go to standard error. A delegated deployment returns its own exit status.

</details>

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

Run `bundle install` and `bundle exec rake`. Set `SUADA_BROWSER_TEST=1` to include the Chrome checks.

[MIT license](LICENSE.txt)
