# Component examples

Each example pairs the source with its rendered slide in the [online manual](https://ydah.github.io/suada/docs/components.html). Switch between Preview and Code to compare the result with its Markdown. Use the arrows to step through changes.

For comparisons, timelines, charts, checklists and code with output, see [standard components](standard-components.md). For individual diagram elements, see [arrows and shapes](diagrams.md). See [data structures](structures.md) to draw arrays, linked lists, maps and trees or replay stack and queue operations. Use [live controls](stopwatch.md) to time a demo, reveal an answer or pick an item at random.

To try an example locally, start in an empty directory. Save the Markdown as `deck.md` and add any files named in the example. For the same typography and colors, save the [demo stylesheet](https://ydah.github.io/suada/reference/slides.css) as `css/slides.css`. Run `suada preview deck.md`. See the [syntax reference](syntax.md) for all supported attributes.

## Headings and inline styles

The first heading supplies the slide title. Use emphasis for a distinction and inline code for a literal value.

```markdown
# A café order

The customer ordered **two** coffees with *oat milk*.

The receipt shows `quantity = 2`.
```

## Lists and steps

Advance once to reveal the second item. `carry` keeps the title while the new list replaces the old one.

```markdown
# Make the coffee

1. Grind the beans.

+++ {carry}

1. Grind the beans.
2. Heat the water.
```

## Block quotes

Prefix the customer’s words with `>`. Leave a blank line before the reply.

```markdown
# Confirm the order

> Could I have one decaf?

One regular and one decaf, both with oat milk.
```

## Tables

The trailing colons in the separator row align the numbers to the right. A table can also [come from CSV](sources.md#make-a-table-from-csv) or [become a chart](standard-components.md#bars).

```markdown
# Morning sales

| Drink | Cups | Price per cup |
| ----- | ---: | ------------: |
| Latte |   12 |          €3.50 |
| Mocha |    8 |          €4.00 |
```

## Code with line focus

`lines` shows line numbers. `focus=2` dims the surrounding lines so the calculation stands out.

```markdown
# Count the cups

~~~ruby {lines focus=2}
orders = [12, 8]
cups = orders.sum
puts cups
~~~
```

## Code diff

With `diff`, a leading minus marks the removed line and a leading plus marks its replacement.

```markdown
# Count cups instead of orders

~~~text {diff}
 orders = [12, 8]
-cups = orders.size
+cups = orders.sum
~~~
```

## Image

Save [tile.svg](../spec/fixtures/decks/content/tile.svg) beside the deck. Give the image its own paragraph.

```markdown
# Cup labels

![Teal square for decaf cups](tile.svg){width=180px fit=contain}
```

## Audio

Save [tone.wav](../spec/fixtures/decks/content/tone.wav) beside the deck. Press Play to hear the short tone.

```markdown
# Order ready

![A short 440 Hz tone](tone.wav)
```

## Video

Save [sample.webm](../spec/fixtures/decks/content/sample.webm) and [tile.svg](../spec/fixtures/decks/content/tile.svg) beside the deck. The poster provides a still image for print. Save this rule as `css/clip.css` to enlarge the 16-pixel clip. The light theme supplies the rest of the slide styles.

```css
.suada-slide video { width: 440px; height: 440px; }
```

```markdown
---
theme: light
---
# Color sample

![A short color test clip](sample.webm){poster=tile.svg}
```

## Footnotes

Follow the numbered link to the definition, then use the return link to go back.

```markdown
# The morning rush

We served 20 cups before noon.[^count]

[^count]: The register recorded 12 lattes and 8 mochas.
```

## Math

Single dollar signs put a formula in the sentence. Double dollar signs put the calculation on its own line.

```markdown
# Share of latte orders

We sold $12$ lattes out of $20$ drinks.

$$\frac{12}{20} = \frac{3}{5}$$
```

## Motion spans

Advance to swap the two tasks. Matching [motion keys](syntax.md#motion-attributes) tell Suada which words move together.

```markdown
# Change the order

First [brew coffee]{k=brew}, then [warm milk]{k=milk}.

+++ {carry}

First [warm milk]{k=milk}, then [brew coffee]{k=brew}.
```

## Highlights

Advance to draw a highlight across the special request.

```markdown
# Read the label

Two coffees, one decaf.

+++ {carry}

Two coffees, [one decaf]{mark=a wipe}.
```

## Callouts

The callout points to the span named `remaining`. The `below` flag places the explanation under it when space permits.

```markdown
# Check the shelf

Paper cups remaining today: [12]{k=remaining}

::: {call=remaining tone=b below}
Open another pack at 10.
:::
```

## Typed component

Save this template as `components/notice.html`. The [slot contracts](syntax.md#layout-contracts) require one heading and one body block.

```html
<template data-component="notice">
  <aside>
    <h2><slot name="title" accepts="inline" arity="1"></slot></h2>
    <slot name="body" accepts="blocks" arity="1"></slot>
  </aside>
</template>
```

```markdown
# Closing time

::: {use=notice}
## Last orders

Take the final order at 5:45 pm.
:::
```

## Nested components

Save the outer template as `components/shift.html`. Its body accepts exactly one component.

```html
<template data-component="shift">
  <article>
    <h2><slot name="title" accepts="inline" arity="1"></slot></h2>
    <slot name="body" accepts="component" arity="1"></slot>
  </article>
</template>
```

Save the inner template as `components/tasks.html`. It accepts one list. Suada supports up to three [component levels](syntax.md#typed-components).

```html
<template data-component="tasks">
  <aside>
    <slot name="body" accepts="list" arity="1"></slot>
  </aside>
</template>
```

```markdown
# Shift handover

::: {use=shift}
## Evening team

::: {use=tasks}
- Clean the grinder.
- Refill the cups.
:::
:::
```

## Explicit slots in a custom layout

Save this layout as `layouts/example.html`. The template places the question first even though the Markdown gives the answer first.

```html
<section class="suada-slide">
  <h1><slot name="title" accepts="inline" arity="1"></slot></h1>
  <slot name="question" accepts="quote" arity="1"></slot>
  <slot name="answer" accepts="blocks" arity="1"></slot>
</section>
```

```markdown
# Tomorrow’s order

::: {slot=answer}
Bring two bags of beans.
:::

::: {slot=question}
> What should we bring tomorrow?
:::
```
