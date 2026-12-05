<!-- {"key":"text-morph"} -->
# [a + b]{k=equation morph=text}

+++

# [a + c]{k=equation morph=text}

---

<!-- {"key":"staggered-entry"} -->
# Staggered entry

+++ {stagger=100}

# Staggered entry

- [First]{k=first in=rise}
- [Second]{k=second in=rise}

---

<!-- {"key":"sink-exit"} -->
# Sink exit

[Remove this term]{k=term out=sink}

+++

# Sink exit

One term remains.

---

<!-- {"key":"instant-exit"} -->
# Instant exit

[Temporary label]{k=label out=none}

+++

# Instant exit

The label is already gone.

---

<!-- {"key":"binomial"} -->
# Expand

$$(a+b)^2$$

+++

# Expand

$$a^2+2ab+b^2$$

---

<!-- {"key":"focus-lines"} -->
# Focus a line

```ruby {lines focus=1}
subtotal = 15
total = subtotal + 3
```

+++

# Focus a line

```ruby {lines focus=2}
subtotal = 15
total = subtotal + 3
```

---

<!-- {"key":"diff-lines"} -->
# Replace a calculation

```text {lines}
total = 15
```

+++

# Replace a calculation

```text {lines diff}
-total = 15
+total = subtotal + tax
```

---

<!-- {"key":"combined-glyph"} -->
# Keep a grapheme together

```text {glyphs k=sequence}
🇯🇵 👩‍💻
```

+++

# Keep a grapheme together

```text {glyphs k=sequence mark-a='👩‍💻'}
👩‍💻 🇯🇵
```
