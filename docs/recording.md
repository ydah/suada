# Record and retake one section locally

The [recording experiment](../lib/suada/examples/recording/index.html) takes a **local projection video** as its source. It captures only frames drawn from that video onto a 1280×720 canvas. It never requests access to a screen, window or camera. The page has no upload service. Microphone capture is optional and off by default.

1. Produce a silent projection video. For the bundled parser example, run `suada export video lib/suada/examples/deck.md --edition web -o talk.webm` from the checkout.
2. Open `lib/suada/examples/recording/index.html` in a desktop Chromium browser with WebM recording support. In an installed gem, the example is under the directory printed by `gem which suada`, alongside `suada.rb` in `suada/examples/recording/`.
3. Choose the exported file. Verify the picture before recording. The tool cannot detect private material already in a video. Move the playhead to the desired starting point. Enter a chapter name and, optionally, one caption that will be visible for that section.
4. Enable **Include microphone** only if you want to add narration. Choose **Record section** and allow microphone access if prompted. **Stop take** ends the section and releases the microphone. Playback also stops the take at the end of the file.
5. Append more sections or select a previous one under **Take**. Seek the source again. **Record replacement** replaces that section when the take ends. Later sections retain their recordings. The preview recomputes chapter and caption offsets from the new durations.
6. Choose **Combine sections**. Keep the tab visible while it plays through the takes in real time. Review the result and download the WebM and both WebVTT files. Close the tab to discard the in-memory recordings.

The experiment uses browser media clocks. Decoding gaps, background throttling and device latency can introduce drift. Check synchronization before publishing. For frame-timed exports, use `suada export video` with an external audio track and captions. Browser permissions can limit microphone use on local files.

The timing and track tests run with `node --test lib/suada/examples/recording/recording.test.cjs`. The optional `bundle exec ruby lib/suada/examples/recording/smoke.rb` records a synthetic silent video in Chrome, replaces its first section and combines the result without requesting microphone access.
