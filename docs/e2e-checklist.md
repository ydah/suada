# Browser release checks

Run `SUADA_BROWSER_TEST=1 bundle exec rspec spec/integration/live_browser_spec.rb spec/integration/steps_browser_spec.rb spec/integration/preview_updates_spec.rb` for the browser checks below. Run `bundle exec rspec spec/suada/remote_session_spec.rb` for role permissions, controller-only notes, and state replay. The remote browser test uses separate Chrome contexts on loopback.

Use a three-slide deck with two sections, a skipped middle slide, and speaker notes in Japanese. Run the commands from the deck directory.

- Run `suada preview`. Navigate to the last slide, save a change and confirm the text updates and the URL retains its slide key.
- Introduce an invalid layout reference. Check that the error includes the file and the last successful slide stays visible. Repair the reference and confirm the error clears.
- Press O to open the overview. Choose a slide with the arrow keys and Enter. Press O and Escape to return to the current slide.
- Run `suada present`. Click **Open audience window**. Move forward and back from both windows. Confirm both display the same slide and skip the middle slide.
- Check the next slide and Japanese notes in the presenter window. Confirm the audience window shows only the slide.
- Press Space to start the clock, cross a section boundary, and pause it. Check that the section totals and clock stop while paused and resume together.
- Focus the audience window and press F. Check full-screen presentation on the target display. End the presentation and confirm the local server stops.
- Serve the output of `suada build` with a static HTTP server. Open a slide by its URL hash, then navigate using arrow keys, Page Up, and Page Down.

For a multi-step deck, open a URL ending in `#sum/2`. Go back to step 1, advance into the following slide, then go back to the last step of the preceding slide. Check that preview reloads keep the hash and that the presenter and audience show the same step. Export with `--steps all` and compare the page count with the total number of steps.

Play the [motion catalog](motion-catalog.md) from `#heading` to `#reduced`. Compare the marker and callout in the browser with their printed positions. Switch the operating system or browser to reduced motion, reopen `#marker/2` and confirm that the finished marker is visible immediately.

For a venue check, run `suada present --remote` on a trusted LAN. Scan the controller QR with a phone and open the viewer QR on another device. Advance a step, draw, toggle blackout, and reconnect the viewer. Use the phone and projector together to check the 100 ms target on the venue network.
