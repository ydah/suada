<!-- {"key":"shift-reduce"} -->
# Shift and reduce

```text
expr -> NUMBER '+' NUMBER
```

A shift consumes the next token and pushes it onto the stack.

+++ {carry}

| Stack | Unread input | Action |
| --- | --- | --- |
| empty | `12 + 7` | Shift `12` |
| `12` | `+ 7` | Shift `+` |
| `12 +` | `7` | Shift `7` |
| `12 + 7` | empty | Reduce to `expr` |
