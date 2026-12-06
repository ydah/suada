# Compatibility

Suada requires Ruby 3.4 or later. The gem builds static HTML, CSS and JavaScript. Chrome or Chromium is required on the machine that runs visual export and lint through Ferrum.

The 1.0 acceptance matrix covers the two newest stable browser releases on the listed systems. A check records the browser and operating system actually used.

| Browser | macOS | Windows | Linux |
| --- | --- | --- | --- |
| Chrome | Chrome 158.0.8127.108 on macOS 26.3 passed the browser suite. Chromium 159.0.8154.6 also passed the viewer smoke test. | Native browser coverage pending. Windows CI passed CLI and LSP path checks. | Chrome runs in CI. Two-release coverage pending. |
| Firefox | The Playwright Firefox 159.0 build passed the viewer smoke test. Two stable Firefox releases are pending. | Both releases pending. | The Playwright smoke test runs in CI. Two stable releases are pending. |
| Safari | Safari 26.3 on macOS 26.3 opened a published deck at step 2 and returned to step 1 by keyboard. The accessibility tree exposed the slide heading, position and navigation controls. Playwright WebKit 27.2 passed the viewer smoke test. Coverage of the two newest native releases is pending. | No supported release. | No supported release. |

The [browser compatibility workflow](../.github/workflows/browser-compatibility.yml) exercises Chromium, Firefox and WebKit on Linux and macOS. It checks direct links to a step, keyboard navigation and reduced motion.

## Accessibility checks

- Keyboard in the audience viewer and preview. Advance and return with the arrow keys, open the outline as a link, and use `O` to open the preview's slide overview. In presenter mode, `?` opens keyboard help.
- Text alternatives. Use a descriptive title and image descriptions. The viewer provides a text outline and labels the slide controls. PDF export includes document tags and bookmarks.
- Reduced motion. The automated Chrome cases check that the final slide, glyphs, marks and callouts appear without active transitions when the browser reports a reduced-motion preference.
- Screen reader. Verify the active slide heading and position announcement, control names, and focus restoration with VoiceOver, Narrator or NVDA. Manual assistive-technology verification is pending.

See the [presentation checklist](e2e-checklist.md) for rehearsal results and venue checks.

## PPTX

Google Slides imported three steps from an image-based Suada PPTX and retained the notes for each step. The local Keynote installation rejected both the Suada export and a control file from python-pptx. PowerPoint and Keynote app checks remain open.
