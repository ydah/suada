# Source excerpts and traces

The bundled [parser talk](../lib/suada/examples/deck.md) uses a real Ruby excerpt and a six-step trace. Copy the whole example directory before experimenting so the Markdown, assets, and configuration stay together.

```sh
cp -R "$(gem which suada | sed 's|suada.rb$|suada/examples|')" parser-talk
cd parser-talk
suada trace expr.json --key parse -o parse.md
suada check deck.md --edition stage
suada snippets deck.md --check
suada snippets deck.md --update
suada preview deck.md --edition stage
```

The first check of an unpinned excerpt reports an addition and returns 1. Review the displayed file and lines before updating the lock.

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
