# Check a packaged gem

Run this check on a trusted local build before release. It executes the code in the supplied gem. Use the supported Ruby version and an installed project bundle with cached `.gem` archives for the local platform. The browser pass also needs Chrome and the cached Ferrum dependencies. RubyGems may build native extensions, so keep the local build tools available.

From the repository root, build a candidate and pass its exact path to the check.

```sh
candidate=$(mktemp -d)
bundle exec gem build suada.gemspec --output "$candidate/suada.gem"
bundle exec ruby spec/bench/package.rb "$candidate/suada.gem"
SUADA_BROWSER_TEST=1 bundle exec ruby spec/bench/package.rb "$candidate/suada.gem"
```

The script prints the version and SHA-256 of the supplied package. Keep those lines with the test results. Each invocation uses a new temporary home, isolated gem paths and `gem install --local`. The temporary directory contains links to dependency archives from the project bundle. If an archive is missing, restore the local cache for that Ruby and platform before rerunning. The check does not install anything globally.

## Acceptance checks

1. Run the installed CLI and compare its version with the package. Regenerate the parser trace from the installed `expr.json` and compare it byte for byte with `parse.md`.
2. Build a writable copy of the packaged example. The stage edition contains `intro parse walk detail close`. The web edition contains `intro parse close`. Both must have a reader page and omit private files. Also build a single-file stage backup.
3. Start the stage session through the installed Ruby API, jump to `parse/4`, visit `detail` and return. Create a new session from the checkpoint. Confirm blackout and a paused timer at `parse/4`. Project, adopt the short route, and advance to `close`.
4. Verify the web inventory through `publish`. The delegated process only prints a local success marker. No upload, Git tag or release is performed.
5. With `SUADA_BROWSER_TEST=1`, install Ferrum from the same cache and run offline preflight on both editions at 1280×720. Compare every successful HTTP and file visit with the slide keys and step counts in the built manifests.

## Recorded run

On 2026-12-15, both commands passed on macOS 26.3 arm64 with Ruby 3.4.13 and Chrome 159. The development build used the existing version string `1.0.0`. Its SHA-256 was `4db64eeec41718ca3c5b73b2fffaa07d54ad3afd7380791dbec827d8229c37b3`. The browser visited all 11 stage states and all 8 web states over both HTTP and file URLs, for 38 successful visits.

Repeat the check for the exact release package after any changes. This run used the local Ruby installation and cached platform gems. It did not test a clean operating system, physical projection, LAN latency or assistive technologies. The recovery check recreates the Ruby session from disk. The separate repository test in `spec/integration/stage_browser_spec.rb` kills and restarts the server.
