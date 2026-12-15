# Measure save-to-preview latency

Run `bundle exec ruby spec/bench/preview.rb` from the repository root with Chrome and the development bundle installed. The benchmark starts a local `suada preview` server, opens a temporary 300-slide deck and waits for the first render. To check the setup quickly, set `SUADA_BENCH_RUNS=3`. Use the default 100 saves for the acceptance test.

The deck follows the list, code and prose mix in [the compile benchmark](../spec/bench/compile.rb). Slide 152 quotes lines 2–3 of a local Ruby file. Each edit changes a variable name, alternating short and long names so the highlight must move. The Markdown stays unchanged.

The monotonic timer starts immediately before the replacement file is renamed over the source. It stops when Chrome confirms a newer preview generation with exactly one mounted slide, the expected slide key and step, and the complete new code. The highlight must cover the centers of the marked glyphs in `1 + 2` and have stable geometry for two consecutive animation frames. Fonts must be loaded and animations finished. The measurement includes file watching, compilation, server updates, browser layout and the browser automation round trip. It excludes initial startup and staging the temporary file.

The script exits unsuccessfully if a render fails or times out, or if p95 exceeds 300 ms. It uses the nearest rank, so the 95th fastest sample determines p95 for 100 saves.

## Recorded runs

Both runs on 2026-12-15 met the p95 target. One save in the repeat run took 316.1 ms.

| Run | Saves | Minimum | Median | p95 | Maximum | Above 300 ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| First | 100 | 164.2 ms | 183.2 ms | 216.3 ms | 216.5 ms | 0 |
| Repeat | 100 | 166.4 ms | 199.9 ms | 265.9 ms | 316.1 ms | 1 |

The host used macOS 26.3 on an Apple M4 Pro, Ruby 3.4.13 arm64 and headless Chrome 159 at 1280 × 800 with a device scale factor of 1. Chrome reported the computed code font family as `monospace`. The input Markdown SHA-256 was `7be5fb76f075b680dc95b20772c3b22271fc861cbfee77a3bc7072575b6cc235`.

The working tree was based on `e90cc21f3e9ff6d7389109308e8ea0041b10210a` with local changes. The modified preview assets had the following SHA-256 digests.

| File under `lib/suada/assets/` | SHA-256 |
| --- | --- |
| `inspector.js` | `5e24278bc90f1b17bf0ba67d78c430bb3c04b9af6373f33a2b57e24d2cf1461c` |
| `lint.js` | `8a305e8a74906d2b5f2ab3531760db8b4cb0b7b253ab96a73652853518569647` |
| `motion.js` | `febd9eae06822ec2a17402ad16f1a8296c16b3ec8318dbb5aa41e0784a457463` |
