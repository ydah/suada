# Source excerpts and traces

The [parser walkthrough](editions.md) includes a Ruby excerpt and a six-step trace. Copy that example to try the commands below.

## Quote a file

````markdown
<!-- {"key":"rule"} -->
# Reduce

```ruby {src="reduce.rb" region=sum dedent k=rule glyphs lines focus=2 mark-a='left + right'}
```

+++ {carry name=result}

The stack now holds one value.
````

An empty fence can quote a line (`range=12`), an inclusive interval (`range=12-14`), the full file (`range=all`), or a named region. Choose exactly one. The path is relative to the Markdown file containing the fence. The resolved file must be a regular UTF-8 text file inside the root deck directory. The compiler reads its text without running it. A plugin-owned fence, including a Ruby WASM fence, cannot import a file.

```ruby
# suada:start sum
left, operator, right = stack.pop(3)
stack << left + right if operator == "+"
# suada:end sum
```

Use full-line markers with `#`, `//`, `--`, `;`, `/* … */` or `<!-- … -->`. Give each region a unique lowercase name beginning with a letter. Properly nested regions are allowed. The excerpt excludes marker lines. The `dedent` flag removes the common whitespace prefix of nonblank lines and preserves tabs. The first selected line becomes line 1 for `lines`, `focus`, and grapheme-based marks.

Only an explicit `cite=https://example.org/reduce.rb#L12-L14` adds a public link. Check its contents before distributing the deck. To resolve SU0220, check the fence body, file location, encoding, marker pairs, and line count.

### Inspect or pin a quotation

`Suada.compile("deck.md").origins` maps each slide key, step, slot, and zero-based ordinal to its declaration. Quoted blocks also list the source lines and removed prefixes. This table stays in memory and out of the distribution. The language server supports Go to Definition on the fence and Find References from a source line. Open documents may supply unsaved text via `Pipeline::Session#compile(unsaved: {absolute_path => text})`.

`suada snippets deck.md --update` stores file and excerpt digests in `suada-snippets.lock`. Use explicit slide keys. Name the steps and add `k` to individual code blocks for stable identity across edits. Keep the prior text in the private `.suada/snippets.json` cache out of version control and public directories. Running `--check` leaves both files untouched. Changes outside the selected lines are informational. If the local cache is absent, Suada can detect changes but cannot display the previous excerpt. To stop pinning, stop running the check and remove these two files. A project has one lock, so use the same edition each time.

### Compare two files

Use a layout that accepts two code blocks. For instance, save the following as `layouts/compare.html` in a new deck.

```html
<section>
  <h1><slot name="title" accepts="inline" arity="1"></slot></h1>
  <div class="comparison">
    <slot name="code" accepts="code" arity="2"></slot>
  </div>
</section>
```

Set `.comparison { display: grid; grid-template-columns: 1fr 1fr; gap: 1em }` in the theme. Omit citation links inside the grid, or put the two code blocks in separate named slots.

````markdown
<!-- {"key":"change","layout":"compare"} -->
# Review a change

```ruby {src=before.rb range=all compare=before lines}
```

```ruby {src=after.rb range=all compare=after lines}
```
````

The signs indicate insertion (+), deletion (−), movement (↕), or replacement (~). Suada matches unchanged lines first, tracks unique moves, and highlights changed graphemes in paired replacements. Ambiguous repeated lines have no move identity. Line numbers, signs, and alignment gaps stay outside the code text. The existing 2,000-grapheme limit applies to each compared block. Use shorter ranges and repeat the pair with a new `focus` for successive steps.

## Make a table from CSV

With Suada 1.22 or later, a fence with the language `csv` becomes a table. Use `tsv` for cells pasted from a spreadsheet, which are separated by tabs. If the header of a `csv` table has no commas, semicolons or tabs can separate the cells. The first line is the header. Columns of numbers align to the right, also with empty cells or a shared unit such as `120 ms`.

````markdown
# Cups per month

::: {use=line}
```csv
Month,Latte,Mocha
April,"1,200",640
May,"1,650",610
June,"2,100",700
```
:::
````

To read a file, leave the fence empty and add `src`, as in `csv {src=sales.csv}`. The path is relative to the Markdown file. Save the file as UTF-8 inside the deck directory. The preview updates when the file changes. To use some of the rows, add `range` or `region` from [Quote a file](#quote-a-file), and include the header. To use some of the columns, list their names in the order to show them, as in `csv {src=sales.csv columns="Month,Latte"}`.

Cells hold plain text, so Markdown in them stays as written. Put a cell in double quotes if it contains the separator or a line break, and write `""` for a quote inside it. To show CSV as code, omit the language.

## Generate ordinary Markdown

`suada trace INPUT --key parse -o parse.md` validates the Markdown before replacing the output file. The [example JSON](../lib/suada/examples/expr.json) records the state after every parser action. Token IDs stay stable when a token moves between input and stack. A frame has a unique `id`, ordered `stack` and `input` arrays, and a single-line `action`. Each token can appear once per frame. Use separate IDs for identical text. The converter validates structure and references. The producer remains responsible for the grammar and reductions.

Optional `nodes` maps IDs to labels, `edges` lists parent-child ID pairs, and `focus` lists visible IDs to mark. Cycles, missing endpoints, and multiple parents stop generation. For example, a frame may contain the following fields in addition to its stack, input, ID and action.

```json
{
  "nodes": {"sum": "+", "left": "E", "right": "E"},
  "edges": [["sum", "left"], ["sum", "right"]],
  "focus": ["right"]
}
```

Use `--range 8-20` for a one-based subset or `--split 100` to start a new slide after every hundred frames. A slide supports up to 200 steps. Each new slide starts from the complete current state. With `--split 100`, event 101 is `#parse-2/1`. Use `deck.step_names` to look up each generated name. For the sample, `#parse/4` and `#parse/@shift-plus` both show the operator on the stack.

Add `--map` to print a JSON list of the original event numbers, IDs and generated links. Keep this mapping with your local project files.

The final Markdown reference definition holds a checksum. You can edit the generated deck as an ordinary source file. Regenerating over hand edits stops with SU0230. Generate to a separate file and compare the changes. Other SU0230 messages identify invalid input or a failing frame.

### Replay terminal output

Use a JSON file containing saved commands, output, and exit statuses.

```json
{
  "version": "suada.terminal/1",
  "title": "Test run",
  "commands": [{"id":"test","command":"ruby test.rb","output":"1 test passed","exit":0}]
}
```

Each command produces three independently viewable states, ending with the exit status. Suada strips terminal control sequences and displays plain text. It never invokes the commands. Remove private data from the log before importing it.

### Show measurements

For a `.csv` input, install the optional `csv` gem. Keep the header in this order.

```csv
category,value,unit,trials,code,focus
Before,30,ms,10,slow_path,1
After,0,ms,10,fast_path,1
Skipped,,ms,10,disabled,1
```

Each row becomes a step with a bar, a measurement table, and a highlighted code line. Use one unit, nonnegative numbers, a positive trial count, and a valid focus line. Quote multiline code as a CSV string. The scale uses the maximum across the full file, even when selecting a subset. Empty values display as N/A. Zero remains a measured value.

### Produce traces outside Suada

The [example adapter gem](../lib/suada/examples/adapter/suada-sum-trace.gemspec) accepts two unsigned integers separated by a plus sign. It records shifts and reductions in the same format as the hand-written example. From the copied example directory, run the following commands.

```sh
ruby adapter/lib/suada-sum-trace.rb "17 + 17" > addition.json
suada trace addition.json --key addition -o addition.md
```

To package the adapter separately, run `gem build suada-sum-trace.gemspec` from the adapter directory. Keep parser-specific dependencies and checks for valid reductions in the adapter.

### Keep a recorded result for a live Ruby demo

Enable the [Ruby WASM plugin](api.md#experimental-plugins) and supply its local reactor as usual. Include a short recorded value in the fence.

````markdown
```ruby {run recorded='42'}
puts 6 * 7
```
````

**Show recording** cancels a pending run and labels the saved result. **Reset** clears the result and cancels any pending run. The recorded text is part of the distributed HTML. Omit the attribute to keep only **Run Ruby**.

## Check a translated deck

Use matching explicit slide keys across the two decks. For multi-step slides, set `first_step` and name each subsequent step with `+++ {name=…}`. Run `suada translations ja.md --target en.md` to report missing, extra, identical and stale states as JSON. Each new pair starts as stale. Review both decks and then run `suada translations ja.md --target en.md --update` to accept all matching pairs.

The file `en.md.suada-translation.lock` stores digests of titles, visible text and links for the last reviewed pair of decks. Changes on either side require review. The check exits with status 1 for missing, extra or stale states. Identical text alone is informational. Suada never fills untranslated content or edits either manuscript.

## Rename a slide across editions

Open the root deck in an editor connected to `suada lsp`. Rename a slide key to preview coordinated edits to chapter links, edition settings, replacement manuscripts and local CSS selectors, including edition-specific stylesheets. The server uses open documents in preference to disk copies. Clients that support versioned edits can reject stale changes. Suada refuses a conflicting key, including one inferred from another chapter's heading. If the slide has no `key`, the rename adds one to its settings.
