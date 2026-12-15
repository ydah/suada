---
lang: ja
theme: light
---
<!-- {"key":"start","layout":"opening"} -->
# 「1 + 2」を読む

スタックの変化から学ぶ構文解析

---

<!-- {"key":"definition","layout":"quotation"} -->
# 還元とは

> 記号列を規則の左辺に置き換える操作を、還元（reduce）と呼びます。

---

<!-- {"key":"tree","layout":"diagram"} -->
# 足し算の構文木

![根は加算式 E。左から E(1)、演算子 +、数値 2 が並ぶ。](tree.svg)

---

<!-- {"key":"compare","layout":"contrast"} -->
# Shift と reduce

::: {slot=left}
## Shift

次のトークンをスタックに積みます。
:::

::: {slot=right}
## Reduce

規則の右辺を左辺の記号に置き換えます。
:::

---

<!-- {"key":"pop","layout":"code"} -->
# 右辺の長さだけ取り出す

```ruby {focus=2 lines}
def reduce_addition_expression(stack)
  lhs, operator, rhs = stack.pop(3)
  stack << [operator, lhs, rhs]
end
```

---

<!-- {"key":"steps","layout":"table"} -->
# スタックを見比べる

| 操作 | スタック | 未読の入力 |
| --- | --- | --- |
| shift | E(1) + | 2 |
| shift | E(1) + 2 | なし |
| reduce | E(1+2) | なし |

---

<!-- {"key":"summary","layout":"ending"} -->
# 右辺を見つける

`E → E + N` の右辺に一致した3つの記号を、1つの式にまとめました。
