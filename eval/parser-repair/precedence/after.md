<!-- {"key":"precedence"} -->
# Operator precedence shapes the AST

`2` [+]{k=add} `3` [*]{k=multiply} `4`

+++ {carry}

`2` [+]{k=add} (`3` [*]{k=multiply} `4`)

```text
Add(2, Multiply(3, 4))
```
