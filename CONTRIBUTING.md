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

Run the compile benchmark with `bundle exec ruby spec/bench/compile.rb`. Give it the path to a baseline checkout's `lib/` directory to compare both versions on the same deck and machine.

## Test a browser change

Install Chrome or Chromium. Include the browser examples in the default checks.

```sh
SUADA_BROWSER_TEST=1 bundle exec rake
```

Use the [motion catalog](docs/motion-catalog.md) for animation and reduced-motion cases. Follow the [end-to-end checklist](docs/e2e-checklist.md) for a change that affects preview, presentation, or distribution. See the [architecture overview](ARCHITECTURE.md) to find the compiler stage or browser module that owns the behavior.

## Release Suada 1.0

Build the candidate with `bundle exec rake build` and test the packaged CLI from a fresh project. After the candidate's checks pass on `main`, publish it through the [Release workflow](.github/workflows/release.yml).

Count the two-week candidate period from publication on RubyGems. Keep the [syntax](docs/syntax.md), manifest v3, plugin registry and browser API compatible throughout that period. A breaking change starts a new candidate period.

Before the stable release, record the remaining [compatibility tests](docs/compatibility.md), run the [venue rehearsal checks](docs/e2e-checklist.md), and verify the bundled themes and plugins using the published candidate.
