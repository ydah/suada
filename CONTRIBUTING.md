# Contribute to Suada

Install Ruby 3.4 or later. From the repository root, install the dependencies and run the default checks.

```sh
bundle install
bundle exec rake
```

The default task runs RSpec, RuboCop, and Steep. Use the local executable to exercise a change before packaging a gem.

```sh
bundle exec exe/suada layouts site/eclipse/deck.md --explain eclipse/2
```

## Test a compiler change

1. Add or update a focused test in [`spec/suada/`](spec/suada/). Check what an author observes, such as a rendered step or a diagnostic with its source line.
2. Run the [golden integration tests](spec/integration/golden_spec.rb). They compare the manifest and slide HTML with checked-in fixtures.
3. If the output change is intentional, run `UPDATE_GOLDEN=1 bundle exec rspec spec/integration/golden_spec.rb`. Inspect the fixture diff, then rerun without `UPDATE_GOLDEN`.
4. Update the [syntax reference](docs/syntax.md) when a change affects Markdown, layout contracts, or diagnostics. Use an existing tested fixture as the example, or extend a fixture with the new behavior.

Run the parser fuzzer with `bundle exec ruby spec/fuzz/parser.rb`. Save the printed seed and case count if it fails. Set `SUADA_FUZZ_SEED` and `SUADA_FUZZ_CASES` to replay the failing input.

Run the compile benchmark with `bundle exec ruby spec/bench/compile.rb`. Give it the path to a baseline checkout's `lib/` directory to compare both versions on the same deck and machine. The benchmark then fails if a compile takes over 20% more CPU time than the baseline.

## Test a browser change

Install Chrome or Chromium. Include the browser examples in the default checks.

```sh
SUADA_BROWSER_TEST=1 bundle exec rake
```

Use the [motion catalog](docs/motion-catalog.md) to compare animated and reduced-motion states. Check [projection and recovery](docs/stage.md#check-the-venue) on the target equipment. The [architecture overview](ARCHITECTURE.md) identifies the compiler stage or browser module that owns each behavior.

Run the relevant Chrome benchmark with `bundle exec ruby spec/bench/NAME.rb`. Record the commit, OS, Ruby and Chrome versions, fonts and display scale when comparing runs.

| Name | What it checks |
| --- | --- |
| `preview` | 100 source saves on a 300-slide deck. The correct text and highlight must settle within 300 ms at p95. |
| `navigation` | 10,000 operations over 3,000 states, including reconnection. Check retained nodes, heap and stale frames. |
| `recovery` | 20 forced restarts. Check the restored position, a black audience window before approval and a paused clock. |

For plugin tests, point `SUADA_MERMAID_JS` and `SUADA_RUBY_WASM` at the [local runtimes](docs/api.md#experimental-plugins). For recording changes run `node --test lib/suada/examples/recording/recording.test.cjs` and `bundle exec ruby lib/suada/examples/recording/smoke.rb`.

## Preview the documentation

Run `bundle exec ruby site/build.rb tmp/site`, then `bundle exec ruby -rwebrick -e 'WEBrick::HTTPServer.new(Port: 8000, BindAddress: "127.0.0.1", DocumentRoot: "tmp/site").start'`.
Open [the local site](http://127.0.0.1:8000/). Rebuild after editing the source.

Edit the Markdown in `docs/`. Register new pages in `GUIDES` or `REFERENCE` in [the site builder](site/build.rb). The builder generates the menu, search index and printable reference manual. The diagnostic list comes from `Suada::Diagnostics::EXPLANATIONS`.
In [Component examples](docs/components.md), give each slide its own level-two heading. Place any HTML templates or CSS before the Markdown fence. The build compiles each example in a fresh directory and embeds its single-file viewer.

Run `bundle exec rspec spec/integration/site_spec.rb` to check links and command coverage. The [Pages workflow](.github/workflows/pages.yml) deploys changes on `main`.

## Release Suada

Run the package check on a trusted local build. It uses temporary gem paths and cached dependency archives. Keep the local platform's Ruby build tools available. The browser pass adds Ferrum and checks each installed example over HTTP and file URLs.

```sh
bundle exec rake build
candidate="pkg/suada-$(bundle exec exe/suada version).gem"
bundle exec ruby spec/bench/package.rb "$candidate"
SUADA_BROWSER_TEST=1 bundle exec ruby spec/bench/package.rb "$candidate"
```

Record the package SHA-256 and [compatibility results](docs/compatibility.md). Verify the installed CLI, trace, both editions, detour, paused recovery, short route and local publish check. After the release commit passes CI on `main`, publish it through the [Release workflow](.github/workflows/release.yml).
