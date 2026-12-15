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

## Parser deck repair

Four short parser decks were seeded with real Suada errors. Each deck was given to a fresh native Codex agent with its prompt, the syntax reference, and the initial checker diagnostics. Each agent submitted one repair without further compiler feedback. The exact model identifier and sampling settings were unavailable.

**4 of 4 decks passed after one repair.** All four started with a checker error by design. The run used Suada 1.0.0 at `01ad5ff`. It measures one-attempt repair on these inputs.

| Deck | Initial diagnostic | Confirmed in the repaired build |
| --- | --- | --- |
| Lexing ([before](parser-repair/lexing/before.md), [after](parser-repair/lexing/after.md)) | `SU0200` for an unsupported step attribute | The PHP source remains visible in both steps. The second step identifies the tokens. |
| Precedence ([before](parser-repair/precedence/before.md), [after](parser-repair/precedence/after.md)) | `SU0500` for a duplicate motion key | Both operators retain distinct keys across the steps. The last step shows multiplication nested under addition. |
| Shift and reduce ([before](parser-repair/shift-reduce/before.md), [after](parser-repair/shift-reduce/after.md)) | `SU0405` for a missing required title | Both steps show the production rule and heading. The action table ends with a reduction after three shifts. |
| Dangling else ([before](parser-repair/dangling-else/before.md), [after](parser-repair/dangling-else/after.md)) | `SU0101` for an invalid notes mode | Both PHP examples and both private notes survive. The repair also corrects the highlighted line in the braced example. |

Replay the saved replies through the same checker to reproduce the [JSON result](results/codex-parser-repair.json).

```sh
SUADA_EVAL_PROMPTS=eval/parser-repair/prompts.json \
  bundle exec ruby eval/generate.rb -- ruby eval/parser-repair/replay.rb
```

## Regression checks for parser repairs

The four exact prompts in `parser-repair/prompts.json` also receive content and public-output checks. The harness checks the saved examples' slide keys, step counts, token inventory, operator keys and AST, action sequence, highlight lines and private notes. It scans the generated HTML and JSON for the known notes and the repaired deck's notes. These checks target this corpus. Alternative but valid AST notation or differently worded explanations may need a separate rubric.

To include Chrome layout and visibility checks, run

```sh
SUADA_EVAL_VISUAL=1 SUADA_EVAL_PROMPTS=eval/parser-repair/prompts.json \
  bundle exec ruby eval/generate.rb -- ruby eval/parser-repair/replay.rb
```

The report keeps compilation rates separate from `content_pass_rate`, `public_pass_rate` and optional `visual_pass_rate`. A visible overflow or text lost in reduced-motion or print mode fails the visual check. Warnings remain in `visual_rules`. A failed post-compilation check sets exit status 1 even when the deck compiles. Other prompts retain their original compiler-only evaluation.
