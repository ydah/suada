# Compatibility

Suada requires Ruby 3.4 or later. The gem builds static HTML, CSS and JavaScript. Chrome or Chromium is required on the machine that runs visual export and lint through Ferrum.

## 1.1 checks

Local checks used Ruby 3.4.13 on macOS 26.3 arm64, Chrome 159 and FFmpeg 9.0.2. The [packaged gem check](package-check.md) runs with isolated installed gems. The earlier matrix below remains historical.

| Surface | Evidence | Still to verify |
| --- | --- | --- |
| Projection and recovery | Chrome tabs, HTTP and file URLs, [20 forced restarts](recovery-check.md) and [10,000 navigation operations](stage.md#navigation-stress-test) | A projector, an actual clicker, speaker output and p95 latency between devices on the venue LAN |
| Editor and viewer | [100 saves per run](preview-check.md), inspector tests, Node extension tests and Chrome keyboard navigation | Interactive VS Code, two native Safari releases and Windows drive diagnostics |
| Reader | Chrome at 320 CSS pixels, footnote focus return, keyboard captions and accessibility tree checks | VoiceOver, Narrator or NVDA, Orca speech and focus on physical devices |
| PDF and media | Tagged PDF, text extraction, frame counts, synthetic audio, VTT and a silent local retake | Microphone timing and media playback on actual hardware |
| PowerPoint | Archive structure, page and notes selection, image replacement and Morph boundaries | Import, font substitution and playback in PowerPoint and Keynote |
| Plugins | Sample gem modes and recorded-result fallback | Actual Mermaid distribution and Ruby WASM reactor |

The same compiler, fixture, source and edition tests were tried with Commonmarker 3.0.1. The nested list code example in `spec/suada/compiler_spec.rb` lost highlighted spans. Keep the existing `~> 2.10` requirement until that difference is resolved. Browser compatibility automation uses WebKit as a separate check from native Safari.

## Historical 1.0 results

The 1.0 acceptance matrix covers the two newest stable browser releases on the listed systems. A check records the browser and operating system actually used.

| Browser | macOS | Windows | Linux |
| --- | --- | --- | --- |
| Chrome | Chrome 158.0.8127.108 passed the browser suite. Chrome Headless Shell 157.0.8103.78 passed the step navigation and motion tests. | Chrome Headless Shell 157.0.8103.78 and 158.0.8127.107 passed the viewer smoke test. | Chrome Headless Shell 157.0.8103.78 and 158.0.8127.107 passed the viewer smoke test. |
| Firefox | Firefox 160.0.1 and 161.0.1 passed the viewer smoke test. | Firefox 160.0.1 and 161.0.1 passed the viewer smoke test. | Firefox 160.0.1 and 161.0.1 passed the viewer smoke test. |
| Safari | Safari 26.3 on macOS 26.3 opened a published deck at step 2 and returned to step 1 by keyboard. The accessibility tree exposed the slide heading, position and navigation controls. Playwright WebKit 27.2 passed the viewer smoke test. Coverage of the two newest native releases is pending. | No supported release. | No supported release. |

The [browser compatibility workflow](../.github/workflows/browser-compatibility.yml) exercises Chromium, Firefox and WebKit on Linux, macOS and Windows. It checks direct links to a step, keyboard navigation and reduced motion.

The macOS 26.3 and Debian 13 (arm64) tests use the 1.0.0.rc.1 source. The [Windows Server 2025 tests](https://github.com/ydah/suada/actions/runs/47599114668) use the RC source with the [Windows export fix](https://github.com/ydah/suada/pull/12). The viewer smoke test opens a direct step link, returns to the preceding step and jumps to the opening slide by keyboard with reduced motion enabled.

## Accessibility checks

- Keyboard in the audience viewer and preview. Advance and return with the arrow keys, open the outline as a link, and use `O` to open the preview's slide overview. In presenter mode, `?` opens keyboard help.
- Text alternatives. Use a descriptive title and image descriptions. The viewer provides a text outline and labels the slide controls. PDF export includes document tags and bookmarks.
- Reduced motion. The automated Chrome cases check that the final slide, glyphs, marks and callouts appear without active transitions when the browser reports a reduced-motion preference.
- Screen reader. Orca 48.1 with Firefox ESR on Debian 13 logged the active slide heading, the outline link, and both navigation button names. Activating Next by keyboard produced the new position announcement, and heading navigation reached the new slide heading. Audible playback, focus restoration, and checks with VoiceOver, Narrator or NVDA remain pending.

See the [presentation checklist](e2e-checklist.md) for rehearsal results and venue checks.

## PPTX

Google Slides imported three steps from an image-based Suada PPTX and retained the notes for each step. The local Keynote installation rejected both the Suada export and a control file from python-pptx. PowerPoint and Keynote app checks remain open.
