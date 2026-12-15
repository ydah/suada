# Data structures

Use nested lists to draw a tree or a code block to replay stack operations.
Suada generates ordinary slide steps, so the viewer, presenter controls and exports follow the same sequence.
To generate steps, place one `traversal` or `stack` directly on the slide. Omit `active` and `+++`.
To choose a snapshot alongside other components or explicit steps, set `active` to a step number starting at 1.

For links and translations, give the slide a `first_step` name such as `walk`. Suada names the generated steps `walk`, `walk-2`, `walk-3` and so on.

## Tree

Start with one root item. Indent each child under its parent.
The optional `active` number highlights a node in the order it appears in the Markdown.

```markdown
# Expression tree

::: {use=tree active=3}
- Add
  - 1
  - Multiply
    - 2
    - 3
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
