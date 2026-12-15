# Rehearsal, routes and recovery

Try the [parser example](../lib/suada/examples/deck.md). Copy the whole directory, including its layouts and CSS, to a writable location and run the commands there.

```sh
suada rehearse deck.md --edition stage --route main --recoverable
suada rehearse deck.md --edition stage --from parse --limit 5m
suada present deck.md --edition stage --route main --record-run --recoverable
```

Without these options, ordinary `suada present deck.md` keeps the original two-window behavior and creates no run log. Use `--remote` only on a trusted network. Anyone with the controller link can see notes and operate the talk. Share the viewer link for read-only access. The presenter shows its connection status and the round-trip time to the server. A disconnected screen fetches the latest committed state when it reconnects.

## Plan a full and a shorter talk

A stage edition controls which slides exist. Each route lists slides in their original order. The `main` route is the default. Other routes are subsequences of `main` and must keep its last slide. Without routes, the default order omits skipped slides. Supply one positive budget per route slide, using minutes or values such as `1m30s`.

```yaml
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
```

Open **Routes, questions and rehearsal** on the presenter. Find a slide by title, key or a word in the slide body. **Show supplement** saves your current step before jumping. You can open several supplements or queue them. **Return** restores the original step and suspends automatic advances until you navigate again. **Go to slide** makes a regular jump. A bookmark lasts until you reload the presenter.

Selecting a route leaves the projection unchanged. **Use route** changes the next preview and future advances. During a detour the change takes effect on return. Select the original route again to undo a change. With two minutes left after `parse`, skipping `walk` saves three minutes while preserving `close`. The starting limit stays fixed. Set it explicitly with `--limit` or use the starting budget.

## Rehearse

For a video of the public rendering, use `suada rehearse deck.md --edition web` without a route.

Use the timer button or Space to start and pause timing. The forecast uses the median of up to five completed runs with the same plan and starting route. Unmeasured slides use their budget or a remaining section budget. The display marks missing estimates as unmeasured. A paused timer excludes that interval. Blackout stops media and automatic advances while the timer continues. Press M to stop media and show its [poster and description](syntax.md) or press M again to leave fallback mode.

Use **End presentation** at the final step to finalize the recording. **Compare rehearsals** shows sample counts, medians, ranges, and the longest detour per recorded run. Sections over their full budget appear in descending order of excess time. Partial runs use the same full section budgets. Resumed runs, changed routes, and practice starting at `--from KEY` stay separate from full-run estimates. Resetting the timer closes the current run and starts another. You can delete a finished run and its recovery state from the comparison panel.

## Recover after an interruption

1. Start with `--recoverable`. Copy the session ID displayed in the presenter controls.
2. After a crash, run `suada present deck.md --edition stage --resume RUN_ID` with that ID. Use the **new** address or QR code.
3. Open the audience window. Check the step, notes and next preview on the presenter. The audience starts behind a black curtain and the timer stays paused.
4. Click **Project this position**, then resume the clock separately.

Suada checks the edition, display and plan before resuming. If only the source changed, check the warning and review the notes. If the display or plan changed, use the original deck or open your backup at the saved key and step. Keep an offline HTML or PDF handy. Use **Venue check** to test screen arrangement, margins, audio, fallback and the clicker before starting.

## Local data

Only rehearsals and `--record-run` write a visit log. Each private directory under `.suada/runs/RUN_ID/` has metadata and, when recording, an `events.jsonl` file. Each event includes the slide key, step, sequence, elapsed active milliseconds, route and blackout state. The server serializes changes, ignores duplicate or stale requests, and periodically saves a checkpoint while timing when recovery is enabled. It keeps the previous checkpoint. On recovery, a partial trailing log write is set aside. Keep `.suada/` outside published output and out of version control.

If storage fails, the current presentation continues and the operator sees the last successful save time. Keep a manual record of the current position until you can restart with writable storage. To return to the original behavior, omit the edition and run options. A plain build includes every non-draft slide, including supplements.

## Experimental team and reader links

These modes require an explicit stage edition and LAN access. Use a trusted network. All links use plain HTTP. Keep both presenter links and the full terminal output private. Test the exact network and devices before an event.

```sh
suada rehearse deck.md --edition stage --remote --team --follow-edition web
suada present deck.md --edition stage --remote --team --follow-edition web
```

With `--team`, the server prints separate **Copresenter** and **Timekeeper** links. The co-presenter can see the deck and speaker notes. On the host presenter, **Hand over** transfers navigation to the co-presenter. **Take back control** revokes it. Each change starts a new control generation, so a delayed operation from the previous speaker cannot advance the talk. The host retains access to the run list and session closure. The timekeeper sees the remaining time and can choose **Wrap up**, **Hold** or **Clear cue**. These cues reach both presenter screens.

With `--follow-edition web`, send the **Follow** link to readers. The server compiles that public edition separately. The **Viewer** link still shows the stage edition, including any supplements. Readers start in independent mode. **Follow speaker** jumps to the last shared position. Reading ahead, going back or clicking **Read independently** leaves follow mode. Choose **Follow speaker** again to catch up. Slides omitted from the public edition leave readers at the last available position. When changing an explanation for publication, keep corresponding step names in both editions.

Omit the two flags to disable the extra roles and links. Omit `--remote` to keep the server on the presentation computer.

## Navigation stress test

Run `bundle exec ruby spec/bench/navigation.rb` with Chrome and Ferrum. The test generates 1,000 slides with three steps each. It first simulates a disconnect during a request for an uncached slide, then races two requests on reconnection. It walks all 3,000 states and mixes previous, next and seeded random jumps for a total of 10,000 operations. Each operation checks the Ruby session and Chrome viewer against an independent expected position. The check requires a single active slide in the frame with matching key, step and body text. Chrome runs with reduced motion.

On 2026-12-15, the working tree based on `c5b658f` passed with zero position or stale-frame failures. This was one local run on macOS 26.3, Apple M4 Pro, Ruby 3.4.13, headless Chrome 159, system-ui, 1280×720 at scale 1. The input SHA-256 was `949af7d703ac2a59c248ba794edc624863b5394a5719b5078d23ad53df97f33b`. The first position check finished 53.5 ms after navigation began.

| Operations | p95 for the last 1,000 (ms) | Retained nodes | JS heap after GC (bytes) |
| ---: | ---: | ---: | ---: |
| 1,000 | 2.5 | 17,864 | 1,068,624 |
| 2,000 | 2.1 | 35,407 | 1,099,892 |
| 3,000 | 2.0 | 53,056 | 1,106,644 |
| 5,000 | 0.1 | 53,056 | 1,150,588 |
| 10,000 | 0.1 | 53,056 | 1,157,056 |

The viewer caches each fetched slide. The retained node count stopped growing once the first pass finished. Heap usage increased by 6,468 bytes over the final 5,000 operations, then stayed constant across seven idle collections. Longer runs may expose other growth. Timings cover the browser navigation promise on loopback. Physical display latency, LAN propagation, animated transitions and server memory require separate measurements.

The existing `spec/bench/compile.rb` benchmark ran five alternating trials on 300 slides against the same base commit. The current median was 300.7 ms (261.2–376.7), compared with 266.5 ms (256.4–286.2) for the baseline. The median for a single warm edit was 25.4 ms (25.0–33.2). The HTML hashes matched.
