# Changes in Suada 1.1.0

Start with the [parser walkthrough](editions.md). The same deck can now drive a rehearsal, a recoverable presentation and an independently selected public reader. New configuration is optional. Existing manuscripts keep their 1.0 navigation and export defaults. Chrome, Ferrum, rubyzip, FFmpeg and external demo runtimes remain optional for core compilation.

## What changed

The codes in the first column also appear in commit subjects. In a checkout, use `git log --oneline --grep=E06` to locate a change. The evidence column identifies the main checks in `spec/` or a reproducible procedure. Related items that share a compiler pass or runtime are grouped.

| Roadmap | Change and conditions | Evidence |
| --- | --- | --- |
| F01 | Four slides distinguish skipped from draft content. Five stage states and six distribution states remain the defaults. | `integration/edition_spec.rb`, `integration/golden_spec.rb` |
| F02–F04, F06 | Source origins, dependency tracking, unsaved buffers, edition selection and separate input, display and plan fingerprints | `suada/sources_spec.rb`, `integration/edition_spec.rb`, [preview measurements](preview-check.md) |
| F05, A06–A07 | Assemble complete chapters, name steps and validate in-deck targets. Numbered links remain valid. | `integration/edition_spec.rb`, `integration/stage_browser_spec.rb` |
| A01–A05 | File and region excerpts, excerpt-relative focus, citations, pins and side-by-side changes. Only unique moved lines are identified as moves. | [Source examples](sources.md), `suada/sources_spec.rb` |
| T01–T04 | Convert recorded parser states to editable Markdown, preserving identities across a split. Tree edges use keyed rows. | `suada/trace_spec.rb`, [sample](../lib/suada/examples/expr.json) |
| T05–T06 | Replay normalized terminal output or render a fixed-scale CSV sequence. CSV needs the csv gem. | `suada/trace_spec.rb` |
| E01–E05, E07 | Recompute layout, cover, numbering, notes and used assets after filtering and replacement. Keep shared CSS and public plugin files free of private content. | `integration/edition_spec.rb`, `integration/public_boundary_spec.rb` |
| E06, E08–E09 | Compare editions privately, stage a handoff in a new directory and verify the public inventory before delegating deployment. | `integration/delivery_spec.rb`, `integration/public_boundary_spec.rb` |
| V01–V04, V06 | Project layout issues onto the target screen, preview blocked regions and try theme overrides. Measurements cannot establish actual readability in the room. | [Inspector](inspection.md), `integration/visual_spec.rb` |
| A08, V05 | Try seven Japanese typography layouts in the bundled sample. | `integration/visual_spec.rb` |
| V07–V09 | Seek adjacent transitions, inspect key and animation counts, zoom focused text, avoid callout collisions where space permits and flag hidden text in static views. | `integration/steps_browser_spec.rb`, `integration/preview_updates_spec.rb` |
| S01–S05 | Rehearse, detour, return and choose a shorter route while preserving the conclusion. A missing measurement is separate from zero elapsed time. | `suada/stage_session_spec.rb`, [rehearsal](stage.md) |
| S06–S09 | Compare matching runs, rank section overruns and search privately. Presenter preferences are tied to the browser origin, including its port. | `suada/stage_session_spec.rb`, `integration/stage_browser_spec.rb` |
| R01–R04 | Serialize control requests, reject stale commands and restart behind blackout with manual approval. | [Forced restart results](recovery-check.md), `integration/stage_browser_spec.rb` |
| R05–R08, O08 | Patrol HTTP and single-file output, check the venue manually, show each presenter's round-trip time and switch to recorded media alternatives. | `integration/visual_spec.rb`, `suada/media_fallback_spec.rb`, [venue checklist](stage.md) |
| O01–O03, O09 | Search and share the responsive reader, use canonical links under a subpath and select print or handout keyframes. | `integration/edition_spec.rb`, `integration/static_export_spec.rb` |
| O04, O06–O07 | Review PowerPoint losses and reconstruct a run with approved audio, VTT and chapter cues. Recorded rendering must match every visit. | `integration/delivery_spec.rb` |
| X01–X03 | Navigate to quoted code, preview workspace-wide key changes and inspect steps in VS Code. | `integration/lsp_spec.rb`, `integration/vscode_extension.cjs` |
| X04–X05 | Compare public steps and optional Chrome pixels. Evaluate content, visibility and distribution separately for four saved parser repairs. | `integration/mcp_spec.rb`, `integration/delivery_spec.rb`, [evaluation](../eval/README.md) |
| X06–X07 | Declare plugin outputs and public assets. Smoke-test live, reduced, static and single-file behavior. Validate custom runtime timing separately. | [Plugin API](api.md), `suada/plugins_spec.rb` |
| Q01–Q05 | Preserve warning-only success, compare parser versions, stress navigation and check public boundaries and accessibility. | [Compatibility matrix](compatibility.md), [navigation benchmark](stage.md#navigation-stress-test) |
| Q06–Q08 | Package the example and documentation and exercise a fresh install from the local gem cache. | [Walkthrough](editions.md), [package procedure](package-check.md) |

## Experiments and how to disable them

| Roadmap | Opt-in scope | Disable or reverse |
| --- | --- | --- |
| A09 | `translations` compares explicit keys and review fingerprints. A human reviews the translation. | Stop running the command. Retain the translated files. |
| T07 | Ruby WASM fences can supply a saved result for cancellation and reset. | Remove the recorded attribute. Use a plain code fence to disable execution. |
| T08 | The sum parser adapter is an example gem. | Use saved JSON without installing an adapter. |
| V10, X08 | Inspector-only spacing trials and layout comparisons reuse existing slot assignments. They cannot rewrite arbitrary manuscripts. | Close the inspector or discard copied CSS. |
| S10, R09 | `--team` adds co-presenter handoff and a timekeeper with fixed cues on a trusted LAN. | Restart without the flag. |
| O05 | `--editable --mixed` rasterizes unsupported whole pages. | Omit both options for an image deck. |
| O10 | [Local retake example](recording.md) records a selected projection video. One caption per section, possible drift on re-encoding. | Close the local recorder and keep the original video. |
| O11 | `--follow-edition` serves an independently navigable public reader link. | Restart without that flag. |

## Verification and rollback

On macOS arm64 with Ruby 3.4.13, five alternating 300-slide compilations had a median of 276.3 ms against 276.9 ms on `c5b658f`. HTML hashes matched. A warm single-slide edit took 27.4 ms at the median. Parser fuzzing covered 10,000 inputs. The four saved repair examples passed after repair. These results describe the tested inputs and environment. See [compatibility](compatibility.md) for remaining hardware and application checks.

To return to a single manuscript, expand excerpts into regular fences, combine chapters, replace named anchors with numbers and remove edition-only metadata. Keep the verified public directory intact. An older CLI cannot enforce exclusions in `suada.yml` and may distribute the whole deck. Restore the last verified directory as a unit. Keep a separate stage HTML and all-steps PDF for presentation fallback.

This is a source and package candidate. Publishing a gem and tagging a release are separate operations.
