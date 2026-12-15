# Inspect a talk before presenting

Run `suada preview deck.md --editor vscode` and choose **Inspect**. The inspector renders a separate copy of the current step. Arrow keys still navigate the deck. Closing the panel restores the original viewer. No inspection data, outlines or guides are added to exports.

- **Venue** shows the scale, letterbox margins and smallest projected CSS font size. Enter the actual screen dimensions. Reserve the lower edge in screen pixels for subtitles, a video inset or a blocked sight line. The tinted band shows only the portion inside the slide. Enable **Speaker video**, then choose a corner and percentages of screen width and height to reserve a second area. Each flagged rectangle has a separate button. Select a row to highlight it, open the source line or zoom in. Reduced motion keeps the outline. Use **Zoom to selection** again to reset, or navigate to another step.
- **Layout and sources** lists declarations and the compiler's layout selection trace. Select a slot to open its declaration or the original quoted file. The comparison reuses the current slot assignments in a copy of each layout. It checks counts and built-in types and reports missing slots and overflow. Selecting a layout compares its text order and overflow count against the current step. Review the proposed layout name and run `suada check` after editing the source. Reassigning content or validating custom slot predicates still needs a compilation. **Try spacing** is an opt-in experiment that tests smaller padding at the existing font size. It suggests splitting the step when no tested fit meets the minimum text size.
- **Motion** replays the transition from the preceding step using the viewer's timeline. Drag the slider to stop on a frame. The counter shows the number of browser animations on the frame and its descendants. Select a key to mark its source and destination. Cut transitions and reduced motion have no intermediate frames.
- **Theme overrides** previews the light, dark and talk palettes, padding, typeface and morph duration. Copy the generated rules into a late-loading stylesheet such as `css/zz-local.css`. Reset the controls or reopen preview to discard changes. Nothing writes to the manuscript.

For a full Japanese example, open the [typography deck](../lib/suada/examples/typography/deck.md) in the checkout or copy the whole directory alongside a new deck. Its seven explicitly selected layouts are local to the example. Inspect the code and punctuation at the actual target widths. Test fonts, line breaks and contrast on the projector before committing to the design.

## Guide attention during a presentation

In the presenter window, press **Z** or select **Focus zoom** to enlarge the highlighted lines in the first keyed code block with dimmed lines. Without a line focus, the control targets keyed marks. The audience follows the selection. Each window fits it inside the canvas at up to 3× magnification. A window that prefers reduced motion or lacks room for magnification shows a static outline. Press **Z** again to restore the original view. Changing steps, jumping or resizing the slide area also resets the view.

Callouts first try the requested side of the target, then the opposite side. If another callout occupies both positions, Suada looks for free space above or below the earlier labels. Inspect crowded slides at full size. If no placement fits, split the annotations across steps.

## Preflight and offline checks

Install Chrome or Chromium and the optional `ferrum` gem. Use a private destination for reports because they include source paths and external links.

```sh
suada preflight deck.md --screen 1024x768 --reserve-bottom 120 \
  --offline --report .suada/venue.json
```

For a 1600×900 canvas, this projects the slide at 0.64× with 96 screen pixels above and below it. Only 24 screen pixels of the reserved 120 overlap the canvas, or 37.5 pixels in slide coordinates. A 32 px font projects to 20.48 px. This estimates the size of the em square. Seat distance, projector optics and actual glyph height still matter.

The `suada.visual/1` JSON file separates projection conditions, measurements and offline visits. Measurements identify the slide, step, slot, element, canvas rectangle, rule and source location when available. Contrast on images or partially transparent layers can be `unknown`. Check those areas by eye. Reduced-motion and print comparisons flag text that becomes invisible in those modes. They cannot judge whether the explanation still makes sense. Lint diagnostics retain their usual format. Several rectangles for the same rule may produce a single diagnostic. A reserved-area overlap is a warning by default. Configure `lint.reserved-area` in `suada.yml` to change that severity.

Each `motion-workload` measurement counts keyed elements and motion glyphs in the rendered step. A glyph can also have a key, so the counts can overlap. Use high counts to choose transitions to rehearse on the presentation computer. The report does not measure frame rate.

`--offline` generates a temporary HTTP distribution and a single HTML file and opens both with Chrome's cache disabled. It visits every step including skipped slides. The browser blocks remote requests. A missing stylesheet, broken image, failed font load or unavailable media metadata triggers `SU0813`. Correct the local asset and rerun the command. Intentional hyperlinks appear separately in the report. They still require connectivity. Missing resources can prevent subsequent visual measurements. A successful patrol cannot confirm audio output or an external display connection.

## VS Code

Open **Suada: Open Slide Preview**. Cursor movement highlights matching elements. Overflow buttons and Alt-click return to the matching source line. The motion slider shows approximate movement between adjacent steps of one slide from matching keys. Use the browser inspector for the actual easing, stagger, exits and cross-slide transitions. The extension discards stale selections after a newer preview is requested.
