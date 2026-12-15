# Live controls

Click a control in the preview or focus it with Tab and press Space or Enter. These controls work offline in a single-file HTML export. Each window has its own state, so operate the controls in the window your audience sees.

With `--remote`, viewers can try the controls on their own screens. Their clicks do not change anyone else's view or advance the presentation.

## Time a demonstration

Click the stopwatch or press **T** to start, pause or resume. Advance to the second step to see the same elapsed time. The clock shows minutes and seconds.

```markdown
# Start the brew

::: {use=stopwatch}
:::

+++

# Pour the coffee

::: {use=stopwatch}
:::
```

All `stopwatch` components in a viewer share one clock. It keeps running through slides without a clock, where **T** has no effect. Reload the page to reset it.

The stopwatch runs independently of the presenter timer. The three controls below reset each time you enter a slide or step.

## Countdown

Give the audience time to think. Write the duration as `MM:SS`, from `00:01` through `99:59`. Click the time to start, pause or resume. At zero the clock stops. Click it again to restart. Static exports show the starting time.

```markdown
# Last orders

::: {use=countdown}
00:30
:::
```

## Reveal

Write the question and answer as two paragraphs separated by a blank line. Click **Show answer** to reveal the second paragraph and **Hide answer** to cover it again. The answer is included in the HTML and visible in static exports.

```markdown
# Quick quiz

::: {use=reveal}
What is `2 ** 3` in Ruby?

**8** (2 × 2 × 2)
:::
```

## Picker

Write a flat list of at least two choices. Click **Pick one** to highlight a random item. Each new draw excludes the item just picked. Static exports show the full list without a selection.

```markdown
# Today’s special

::: {use=picker}
- Latte
- Mocha
- Tea
:::
```
