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

## Upgrade an older deck

Run `suada migrate deck.md --dry-run` to see how numeric mark ranges change when counted as graphemes. Run `suada migrate deck.md` to apply the result. Include `--notes step` to switch notes explicitly. A second migration preserves ranges already marked with `syntax_version: 1`.
