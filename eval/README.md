# Deck generation evaluation

Run the four prompts in `prompts.json` with your chosen generator. From a Suada checkout with the development bundle installed, run:

```sh
bundle exec ruby eval/generate.rb -- ./my-generator --model my-model > results.json
```

The harness calls the command once per prompt in file order. The command reads a UTF-8 JSON object from stdin containing `phase`, `prompt`, the installed `syntax` reference, and an `output` instruction. Write the complete Markdown deck to stdout. Send logs to stderr. When the checker finds errors, the harness calls the command once more with `phase: "repair"`, the original `deck` and the shared JSON `diagnostics` array.

The initial pass rate is the fraction of prompts that yield a deck with zero checker diagnostics on the first attempt. The final pass rate includes decks that pass after one repair. The JSON report identifies each prompt and its diagnostic codes on both checks. Exit status is zero when every final deck passes. A generator process failure or empty output interrupts the run.

These rates measure compiler acceptance. Evaluate prompt fulfillment and visual quality separately. Record the generator version, model, sampling settings and Suada commit alongside a report before comparing runs. The repository integration test uses a scripted generator to exercise the repair path.

## Initial model run

One native Codex agent generated four decks in a single run using the prompts and syntax reference. All four compiled on the first check, and all four passed the final check. The harness replayed the saved outputs. It issued no repair request, so this run does not measure repair quality. The generator's exact model identifier and sampling settings were unavailable.

| Prompt | First check | Final check |
| --- | --- | --- |
| Composting slides | Pass | Pass |
| Addition in two steps | Pass | Pass |
| Ruby arrays with a speaker note | Pass | Pass |
| Keyed text morph | Pass | Pass |

We also checked the compiled slide counts, planned duration, carried heading, and shared motion key, along with the Ruby fence and speaker note in the source. The scripted regression test reaches the repair branch. [JSON result](results/codex-initial.json)
