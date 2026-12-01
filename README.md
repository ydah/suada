# Suada

Write a presentation in Markdown, give it an HTML layout, and use CSS to style it. Suada checks that each slide fits the slots in its layout and reports the line and a suggested fix when it doesn't.

[Try an interactive slide](https://ydah.github.io/suada/).

## Start a talk

Install Ruby 3.4 or later, then run:

```sh
gem install suada
suada new talk --theme light
cd talk
suada preview
```

Edit `deck.md` while the preview is open. Use the arrow keys to move. Build a static copy with `suada build` and serve the resulting `dist/` directory over HTTP.

## Write slides

Separate slides with a horizontal rule surrounded by blank lines. Give a slide an explicit key to keep its URL and CSS selectors stable as you edit. An independent HTML comment holds private speaker notes.

````markdown
<!-- {"key":"welcome","section":"Introduction","time":"2m"} -->
# Welcome

- Write content in Markdown.
- Review layout changes in HTML and CSS.

<!-- Explain the example before moving on. -->

---

# Example

```ruby
puts "Hello"
```
````

Set deck-wide options in YAML frontmatter. Supported keys are `layouts`, `css`, `aspect_ratio`, `time`, `breaks`, `lang` and `transition`. A slide can specify `layout`, `skip` (jump over it during presentation) or `draft` (omit it from the output). Pair each section name with a duration. Sections start on the first slide and their durations must add up to the deck's planned time when supplied.

## Show a slide in steps

A line containing `+++` starts another state of the same slide. Each state is checked against its layout. Use `carry` to keep slots that you did not replace. For example, the second step below keeps the title and changes the body.

```markdown
<!-- {"key":"sum"} -->
# Add two terms

Start with 2.

+++ {carry}

Add 3. The result is 5.
```

Open `#sum/2` to link directly to the second step. Arrow keys navigate steps before moving to another slide. Speaker notes belong to the whole slide. Run `suada layouts --explain sum/2` to inspect that step's layout. PDF export prints the last step of each slide by default. Pass `--steps all` to print every state.

### Animate a change

Give content a stable name with `[text]{k=name}`. On a morph transition, a matching name moves between its old and new positions. Use `from=name` for a new element that starts at another element's previous position. Ordinary paragraphs and list items with unchanged text match automatically.

Set `transition` to `cut`, `fade` or `morph` on a step or slide. By default, steps morph and slide boundaries cut. A separator such as `+++ {auto=800}` advances to that step after 800 ms. Use `in=rise`, `in=draw`, `in=fade` or `in=none` to choose an entrance, and `delay=200` to delay it by 200 ms. Direct links and reduced-motion preferences display the final state immediately.

### Follow a calculation

Add `glyphs` to a code fence to track individual characters through an edit. Keep the block's `k` to move the same expression. Use `from` and `flow` on a new block to show which characters produced its result.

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

A marker can select a unique literal or a one-based line and column range such as `mark-a='2:1-4'`. In prose, use `[a phrase]{k=term mark=a wipe}`. A callout points to a named element in the current step. CSS can style `.suada-plate`, `.suada-mark[data-tone="a"]` and `.suada-call[data-tone="b"]`. Set `--suada-morph-duration` or `--suada-enter-lag` on a slide to change its timing. The [motion catalog](docs/motion-catalog.md) includes a 12-slide example.

## Check a layout

Place layouts in `layouts/*.html` next to the deck. Each layout contains one section. Each slot declares a name, the kind of content it accepts and the number of items allowed.

```html
<section class="suada-slide">
  <h1><slot name="title" accepts="inline" arity="1"></slot></h1>
  <slot name="body" accepts="blocks" arity="0..*"></slot>
</section>
```

Suada sends the shallowest heading to `title`, code blocks to `code`, and other blocks to `body`. A standalone Markdown image needs a slot with `accepts="image"`. Use a local PNG, JPEG, GIF, WebP or SVG file. Give an SVG explicit dimensions. For a custom slot such as `left`, wrap the Markdown in `::: {slot=left}` and close it with `:::` on its own line.

Slot types are `inline`, `blocks`, `list`, `code`, `image`, and the reserved `text`. Cardinalities are `1`, `0..1`, `1..*` and `0..*`. With multiple layouts, exactly one must fit, or the slide must select one explicitly. Run `suada layouts --explain welcome` to see the match.

CSS files in `css/` are combined in filename order. Use selectors such as `[data-slide-key="welcome"] .slot-title` to adjust one slide. Suada checks slide and slot references. Syntax highlighting uses Rouge for fenced code with a language name.

## Present and distribute

| Command | Result |
| --- | --- |
| `suada build [-o DIR]` | Write HTML slides, viewer, CSS, images and a manifest. |
| `suada build --watch` | Rebuild on edits to the deck or its resources. |
| `suada preview [--no-open]` | Open a live preview on localhost. |
| `suada present` | Open the presenter view with notes, agenda and timer. Open the audience window from there. |
| `suada export pdf -o talk.pdf` | Print one page per slide using Chrome. |
| `suada lint` | Identify overflowing slots, markers and callouts on each step. |
| `suada publish -- COMMAND [ARG...]` | Check the distribution for speaker notes and presenter files, then run the deployment command. |

PDF export and lint require Chrome or Chromium and the optional `ferrum` gem (`gem install ferrum`). Under Bundler, add `ferrum` to your application's Gemfile. Speaker notes stay in local preview and presenter caches. Serve only the distribution directory.

Build and usage errors write diagnostics to standard error. Build errors and layout warnings exit with 1, invalid command options with 2, and unexpected errors with 3. A delegated deployment returns its own exit status.

## Ruby API

```ruby
require "suada"

deck = Suada.compile("deck.md")
puts deck.slides.first.html
result = Suada.build("deck.md", out: "dist")
puts result.slide_count
```

`slide.steps` contains the rendered states in order. `slide.html` contains all their sections, as does the slide's HTML file in a distribution. Manifest version 2 records the number of steps and the entrance transition for each slide.

## Development

Run `bundle install` and `bundle exec rake`. Set `SUADA_BROWSER_TEST=1` to include Chrome checks.

MIT license.
