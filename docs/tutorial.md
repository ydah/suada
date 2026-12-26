# Make a deck

With Ruby 3.4 or later, install the latest release from RubyGems and preview your first deck.

```sh
gem install suada
suada new demo --theme light
cd demo
suada preview deck.md
```

These guides follow the `main` branch. Run `suada version` to check the installed release. To try unreleased features, add `gem "suada", github: "ydah/suada", branch: "main"` to your Gemfile, run `bundle install` and prefix the commands with `bundle exec`.

Open `deck.md` in your editor. A line containing `---` between two paragraphs starts a new slide. Put `+++ {carry}` before content you want to reveal with the next key press.

```markdown
# Find the total

- Start with 2.

+++ {carry}

- Start with 2.
- Add 3.

---

# The total is 5
```

To reveal a list without repeating it, write `<!-- {"reveal":true} -->` above the heading. See [lists, one item at a time](syntax.md#lists-one-item-at-a-time).

Save the file. Advance with Right Arrow and go back with Left Arrow. Press `O` in preview to see slide thumbnails. Use `suada preview deck.md --editor vscode` to open the Markdown source on Alt-click in the preview.

Run `suada check deck.md` to check the draft. Run `suada present deck.md` when you want a presenter window with notes. Write `<!-- {"layout":"center"} -->` above the heading of a cover or closing slide to center it. Add your own layout in `layouts/` when the built-in layout no longer fits the deck. See [layout contracts](syntax.md#layout-contracts).

`suada lint deck.md` finds text that overflows or is hard to read, and `suada export pdf deck.md -o talk.pdf` writes a PDF. These commands and the PowerPoint export need Chrome and two more gems. Install them with `gem install ferrum rubyzip`, then run `suada doctor` to check that everything is found.

Run `suada build deck.md -o dist` to share the deck on a static web host. Use `suada build deck.md --single-file talk.html` for a file you can open directly in a browser. See the [recipes](recipes.md) for notes, exports and remote control.
