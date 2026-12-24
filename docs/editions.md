# One talk, two editions

Use the installed [parser example](../lib/suada/examples/) to rehearse a Japanese talk about `1 + 2` and distribute a shorter explanation. Work in a new directory. The browser commands need Chrome and Ferrum.

```sh
cp -R "$(gem which suada | sed 's|suada.rb$|suada/examples|')" parser-talk
cd parser-talk
ruby reduce.rb
suada trace expr.json --key parse -o parse.md
suada check deck.md --edition stage
suada preview deck.md --edition stage
```

Open `#parse/@shift-plus` to land on the fourth step. Compare it with `#parse/3`. Edit the quoted region in `reduce.rb`, save it and inspect the change on `walk`. See [sources and traces](sources.md) for pinning and [inspection](inspection.md) for layout and animation checks.

## Select the content first

The root Markdown supplies frontmatter and the first slides. Put `suada.yml` beside it. Append whole slides from the listed chapters without frontmatter. Each edition lists explicit slide keys once in source order. Drafts cannot be selected. This example omits route budgets for brevity.

```yaml
chapters: [parse.md, rest.md]
editions:
  stage:
    purpose: stage
    include: [intro, parse, walk, detail, close]
  web:
    purpose: public
    include: [intro, parse, close]
    keyframes: {parse: [3, 4, 6]}
```

The sample keeps `detail` available for questions by setting `"skip": true`. **Skip affects navigation only.** Omitting `--edition` includes every non-draft slide in static output. Never use it as a privacy filter. A public edition removes speaker notes and rejects `--notes`. Review the selected HTML, shared styles, plugin assets, captions, source excerpts and credits for confidential content.

To answer a question differently on the web, add `replace: {close: answer.md}` to `web`. Write a single non-draft slide in that file with the same explicit key, beginning with `<!-- {"key":"close"} -->`. An edition can also set `css` to a stylesheet directory. Check links, section boundaries and motion origins after filtering. To name the initial step use `"first_step":"question"` in the slide settings. For subsequent steps use `+++ {carry name=answer}`. Link with `[Answer](#close/@answer)`. An unavailable target is a build error.

## Rehearse at three lengths

The included main route budgets nine minutes. Its short route budgets six. The following are practice plans for the same material. The limit changes the clock and leaves the planned slide budgets intact.

| Slot | Practice |
| --- | --- |
| 5 minutes | Run `suada rehearse deck.md --edition stage --limit 5m`. At the shift step, ask the audience to predict the result. Adopt **short** before leaving the parser. It removes three minutes. Trim another minute from the explanation and check the overrun against the clock. |
| 20 minutes | Use `--limit 20m`. Open `detail` from the question queue, return to the exact step and walk through the Ruby reduction. Practice the last part alone with `--from walk`. |
| 45 minutes | Use `--limit 45m --recoverable`. Add a live code walkthrough, compare a second recorded trace, and rehearse changing to the offline backup. The five-slide example supplies the demonstration, leaving time for the live work and questions. |

Start the clock and use **End presentation** to finalize a run. For the venue, keep both backup files private. The preflight report can contain local paths.

```sh
suada preflight deck.md --edition stage --screen 1280x720 --offline --report venue.json
suada build deck.md --edition stage --single-file backup.html
suada export pdf deck.md --edition stage --steps all -o backup.pdf
suada present deck.md --edition stage --route main --recoverable
```

Save the session ID. After an interruption use `suada present deck.md --edition stage --resume RUN_ID`. Confirm the position and choose **Project this position** before restarting the timer. See [stage controls](stage.md) for routes, recording, LAN access and recovery.

## Inspect and hand off a public build

```sh
suada compare deck.md --left stage --right web > comparison.json
suada build deck.md --edition web --reader --base-url https://example.org/talk/ -o dist/web
suada publish deck.md --edition web --dir dist/web -- ruby -e 'puts "Checked locally"'
suada export bundle deck.md --edition web --formats html,pdf,png -o handoff
suada export handout deck.md --edition web --steps keyframes -o selected.pdf
```

Keep `comparison.json` private. It includes both editions. Serve only `dist/web` over HTTP. Open `read.html` to search Japanese substrings or identifiers and jump to the corresponding step. Link to or embed `index.html#parse/@shift-plus`. The share card uses the selected opening slide when Chrome generates a cover. Use `--single-file talk.html --reader` without `--base-url` for a portable copy.

A configured project requires a public edition for publish. Suada checks the exact file inventory and the private receipt under `.suada/builds` before delegating. The example command only prints a message locally. If verification fails, rebuild into a clean directory, review it and run the check again. Restore the last verified directory as a unit if you need to roll back. Older versions of Suada ignore edition filters and can publish the entire manuscript. Keep `.suada/` outside the distribution.

Bundle export stages all requested formats before installing a new directory. Its `contents.json` lists payload sizes, slide keys, final steps, declared CSS fonts and asset credits. Pass `--licenses credits.json` with a JSON object such as `{"figures/tree.svg":"CC BY 4.0, Artist, https://example.org/tree"}`. Only values for included assets are exported. A null entry means the credit still needs review. Font declarations do not establish which system font rendered or grant redistribution rights.

For PDF, PNG, WebP, handout and PPTX, `--steps keyframes` keeps selected intermediate states plus the final step once in source order. Editable PowerPoint output can lose tables, math, boxes, arrows, callouts, line numbers or other styling. Use `suada export pptx deck.md --edition web --editable --mixed --report losses.json -o slides.pptx` to rasterize pages flagged by the exporter. Check the result in the target application.

## Use measured timings

Rehearse the public rendering with `suada rehearse deck.md --edition web` and finish the run. A stage run can be reused only when every visited step still exists and its rendering matches. A hidden visit or changed page number can invalidate the run. Record again if Suada refuses it.

```sh
suada export video deck.md --edition web --run RUN_ID --fps 30 \
  --audio voice.wav --captions cues.json --chapters -o talk.mp4
```

Use an explicitly approved local audio track starting at zero, within one frame of the recorded duration. Install FFmpeg and ffprobe. Supply ordered, non-overlapping caption intervals in milliseconds such as `[{"startMs":0,"endMs":400,"text":"Start"}]`. The optional sidecars are `talk.vtt` and `talk.chapters.vtt`. Choose unused names. The exporter reconstructs visits, pauses and blackouts. It cannot replay live drawing, an interpreter session or a media playhead.

## Retake a section locally

Open the bundled [recording example](../lib/suada/examples/recording/index.html) in a Chromium browser with WebM support. In the copied example use `recording/index.html`. This experiment records frames from a selected local projection video onto a 1280×720 canvas. Check that video for private material first.

1. Select the video, seek to the start and enter a chapter title and optional caption. Enable **Include microphone** only for narration.
2. Choose **Record section**, then **Stop take**. To replace a section, select it under **Take**, seek and use **Record replacement**. Subsequent chapter and caption times adjust to the new duration.
3. Choose **Combine sections**. Keep the tab visible during real-time playback. Check for audio drift and download the WebM and WebVTT files before closing the tab. Recordings stay in memory.
