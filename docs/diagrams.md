# Arrows and shapes

To connect several boxes with arrows, use a [flowchart](standard-components.md#flowchart) or [Mermaid](#mermaid). Use a diagram on its own or put it inside another component. Both components accept an optional short paragraph as a label. Leave the group empty to draw just the symbol.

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

## Mermaid

Paste a diagram in the language of Mermaid into a `mermaid` code block. Suada draws flowcharts and state diagrams as a [flowchart](standard-components.md#flowchart), sequence diagrams as a [sequence](standard-components.md#sequence), mind maps as a [tree](structures.md#tree) and pie charts as a [breakdown](standard-components.md#breakdown), all in the colors of the theme. Set `active` as on those components to highlight a part. This requires Suada 1.37 or later.

````markdown
# From order to counter

```mermaid {active=Pay}
flowchart LR
  A[Order] --> B[Pay]
  B -->|accepted| C[Brew]
  B -->|declined| A
```
````

Arrows must point to boxes, and each box needs its own label. A subgraph becomes a [frame](standard-components.md#flowchart-frames) (Suada 1.38 or later). It needs a title and cannot contain another one. Colors and classes have no effect. For the `loop` blocks of a sequence diagram, other kinds of diagrams and Mermaid's own look, use the [Mermaid plugin](api.md#experimental-plugins).
