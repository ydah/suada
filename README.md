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
  <a href="docs/syntax.md">Slide syntax</a> ·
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

Use explicit keys to animate text and code between steps. See the [syntax reference](docs/syntax.md) and the [motion catalog](docs/motion-catalog.md).

## Check a layout

Run `suada layouts site/eclipse/deck.md --explain eclipse/2` from this repository to see how Suada selects a layout for the second step. Layouts declare which content types fit each slot and how many items the slot accepts. See the [slot contracts](docs/syntax.md#layout-contracts).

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

[MIT license](LICENSE.txt)
