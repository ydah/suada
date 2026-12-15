# Stopwatch

## Time a demonstration

Click the clock or press **T** to start, pause or resume. Advance to the second step to see the same elapsed time. The clock shows minutes and seconds.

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

The stopwatch runs locally in the browser, including in a single-file export. Each window keeps its own time, independent of the presenter timer.
