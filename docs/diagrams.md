# Arrows and shapes

To connect several boxes with arrows, use a [flowchart](standard-components.md#flowchart). Use a diagram on its own or put it inside another component. Both components accept an optional short paragraph as a label. Leave the group empty to draw just the symbol.

## Arrow

Set `variant` to `right` (the default), `left`, `up`, `down` or `both`. A two-way arrow points left and right. The shaft can be `solid` (the default), `dashed` or `bold`. Advance through the exchange between the counter and the kitchen.

```markdown
# Order updates

::: {use=arrow}
Send order
:::

+++ {carry}

::: {use=arrow variant=left style=dashed}
Confirm receipt
:::

+++ {carry}

::: {use=arrow variant=both style=bold}
Sync changes
:::

+++ {carry}

::: {use=arrow variant=up}
Escalate
:::

+++ {carry}

::: {use=arrow variant=down style=dashed}
Return
:::
```

## Shape

Choose `box` (the default), `circle`, `diamond` or `pill`. The default `outline` draws a continuous border. Use `dashed` for a broken border or `solid` to fill the shape. Short labels fit best, especially inside a diamond.

```markdown
# Order status

::: {use=shape}
Order
:::

+++ {carry}

::: {use=shape variant=diamond style=dashed}
Paid?
:::

+++ {carry}

::: {use=shape variant=circle}
Yes
:::

+++ {carry}

::: {use=shape variant=pill style=solid}
Ready
:::
```
