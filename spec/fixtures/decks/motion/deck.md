<!-- {"key":"heading","layout":"center"} -->
# A notebook of sums

+++ {layout=notes carry}

Follow one calculation through its changes.

---

<!-- {"key":"list","layout":"notes"} -->
# Order of operations

- Read the expression.
- Write the answer.

+++ {carry}

- Read the expression.
- Multiply the factors.
- Write the answer.

---

<!-- {"key":"simplify","layout":"bench"} -->
# Remove the neutral term

::: {slot=input}
```text {glyphs k=line}
6 + 0 + 4
```
:::

+++ {carry}

::: {slot=input}
```text {glyphs k=line}
6 + 4
```
:::

---

<!-- {"key":"derive","layout":"bench"} -->
# Multiply first

::: {slot=input}
```text {glyphs k=input}
2 + 3 × 4
```
:::

+++ {carry}

::: {slot=output}
```text {glyphs k=partial from=input flow}
2 + 12
```
:::

---

<!-- {"key":"promote","layout":"bench"} -->
# Use the partial result

::: {slot=input}
```text {glyphs k=original}
2 + 3 × 4
```
:::

::: {slot=output}
```text {glyphs k=partial}
2 + 12
```
:::

+++ {carry}

::: {slot=input}
```text {glyphs k=partial}
2 + 12
```
:::

::: {slot=output}
```text {glyphs k=sum from=partial flow}
14
```
:::

---

<!-- {"key":"plate","layout":"bench"} -->
# Grow the expression

::: {slot=input}
```text {glyphs k=total}
14
```
:::

+++ {carry}

::: {slot=input}
```text {glyphs k=total}
14 + 11 + 5
```
:::

---

<!-- {"key":"marker","layout":"bench"} -->
# Group adjacent terms

::: {slot=input}
```text {glyphs k=group}
14 + 11 + 5
```
:::

+++ {carry}

::: {slot=input}
```text {glyphs k=group mark-a='11 + 5' wipe=a}
14 + 11 + 5
```
:::

---

<!-- {"key":"callout","layout":"notes"} -->
# Locate the [total]{k=target}

+++

# Read the answer

The [total]{k=target} is thirty.

::: {call=target tone=b below}
After adding both terms.
:::

---

<!-- {"key":"replace","layout":"notes"} -->
# [We]{k=we} [predict]{k=verb}

+++

# [We]{k=we} [~~predict~~]{k=verb} [measured]{in=rise delay=600}

---

<!-- {"key":"auto","layout":"notes"} -->
# Check the result

Ready to count.

+++ {auto=1200 carry}

Counting…

+++ {carry}

Thirty.

---

<!-- {"key":"persistent","layout":"center","transition":"morph"} -->
# A new page in the same notebook

---

<!-- {"key":"reduced","layout":"notes","transition":"morph"} -->
# Read at your own pace

The [final value]{k=value mark=a wipe} is thirty.

::: {call=value tone=a below}
All terms accounted for.
:::
