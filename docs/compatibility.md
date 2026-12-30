# Compatibility

Suada requires Ruby 3.4 or later. Run `suada doctor` on the authoring computer to check available tools. Readers can open the exported single HTML file offline. Serve a directory build over HTTP.

| Task | Additional requirements |
| --- | --- |
| Preview and present | A modern browser. Use a trusted LAN for remote controls. |
| Lint, visual checks, PDF, images and handouts | Chrome or Chromium and the `ferrum` gem |
| PowerPoint | Chrome, Ferrum and `rubyzip` |
| Video | Chrome, Ferrum and FFmpeg. Audio validation also uses ffprobe. |
| [Plugins](api.md#experimental-plugins) | The Mermaid plugin needs a local standalone script and Chrome. Ruby demos need a local WASI reactor. |

## What to verify before a talk

The [viewer workflow](../.github/workflows/browser-compatibility.yml) tests Chromium, Firefox and WebKit on macOS, Windows and Linux. It covers step links, keyboard navigation and reduced motion. Test native Safari separately. Coverage of two recent Safari releases remains open.

| Surface | Automated coverage | Check on the target equipment |
| --- | --- | --- |
| Presentation | Chrome tabs, interrupted connections, blackout and server recovery | Projector margins, clicker, sound and venue LAN latency. Follow the [venue checklist](stage.md#check-the-venue). |
| Accessibility | Keyboard controls, accessible names, reduced motion, footnote focus return, captions and a 320 CSS pixel reader | Listen to the active heading and position, move by heading and check focus after navigation. VoiceOver, Narrator or NVDA and Orca audio remain unverified for this version. |
| PowerPoint | Archive contents, page order, notes, image replacement and Morph boundaries | Import into PowerPoint or Keynote. Inspect font substitution, wrapping and transitions. Use the image export or a PDF backup when uncertain. |
| Recording | Synthetic audio, video frame counts, WebVTT and silent section replacement | Microphone access and synchronization after combining takes |

The [developer checks](../CONTRIBUTING.md#test-a-browser-change) describe how to reproduce the browser and package tests. Keep Commonmarker on the supported 2.x line. Version 3.0.1 lost code highlighting inside a list in the compiler fixture.
