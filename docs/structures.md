# Data structures

Use Markdown lists for arrays, linked lists and trees, or a two-column table for a map.
Set `active` to highlight an item, counting from 1. Omit it to show the whole structure without a highlight.

For automatic steps, place one `traversal`, `stack` or `queue` directly on the slide. Omit `active` and `+++`.
The viewer, presenter controls and exports all follow the generated sequence.
To show a single snapshot alongside other components or explicit steps, set `active` to a step number starting at 1.

For links and translations, give the slide a `first_step` name such as `walk`. Suada names the generated steps `walk`, `walk-2`, `walk-3` and so on.

## Array

Write one flat list. The displayed indexes start at 0, so `active=3` highlights index 2.
Advance to narrow the search to the right of 12 and find 18 at index 3.

```markdown
# Find 18

::: {use=array active=3}
- 3
- 7
- 12
- 18
- 24
:::

+++ {carry}

::: {use=array active=4}
- 3
- 7
- 12
- 18
- 24
:::
```

## Linked list

Write the nodes in order as one flat list. Suada draws the links between them.
Advance to insert B. The [motion keys](syntax.md#motion-attributes) keep A and C identifiable as they move apart.

```markdown
# Insert B

::: {use=linked-list}
- [A]{k=a}
- [C]{k=c}
:::

+++ {carry}

::: {use=linked-list active=2}
- [A]{k=a}
- B
- [C]{k=c}
:::
```

## Map

Write a two-column table with a header and at least one entry.
Each key in the first column must be unique and nonempty. `active` counts data rows, skipping the header.

```markdown
# Price of a latte

::: {use=map active=2}
| Drink | Price |
| ----- | ----- |
| Tea   | €3    |
| Latte | €4    |
| Mocha | €5    |
:::
```

## Tree

Start with one root item. Indent each child under its parent.
The optional `active` number highlights a node in the order it appears in the Markdown.

Set `variant=right` to grow the tree from left to right, which leaves more room for long labels and many branches. Suada then chooses a text size that fits. The option also works for a traversal.

```markdown
# Expression tree

::: {use=tree active=3}
- Add
  - 1
  - Multiply
    - 2
    - 3
:::

---

# Release plan

::: {use=tree variant=right}
- Release
  - Write the notes
  - Run the checks
    - Tests on both versions
    - Links in the documents
:::
```

## Traversal

Advance to enter each node, visit its children from left to right, then leave it.
Each node produces two steps, so a slide can show a complete walk of up to 100 nodes.

```markdown
# Depth-first walk

::: {use=traversal}
- Sum
  - Left
  - Right
:::
```

## Stack

Each line adds a step. `push VALUE` moves the next input onto the right end of the stack.
`pop` removes the top value. `reduce COUNT VALUE` replaces the top `COUNT` values with the supplied label.
Suada displays the labels literally and checks that each operation has enough values.

```markdown
# Evaluate a sum

::: {use=stack}
~~~
push 1
push +
push 2
reduce 3 3
pop
~~~
:::
```

## Queue

Each line adds a step. `enqueue VALUE` moves a value from Input to the back of the queue.
`dequeue` removes the oldest value from the front. The highlight marks the next order to serve.

```markdown
# Serve in order

::: {use=queue}
~~~
enqueue A
enqueue B
dequeue
enqueue C
dequeue
~~~
:::
```
