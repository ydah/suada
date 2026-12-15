<!-- {"key":"walk"} -->
# 3つの記号を1つにまとめる

```ruby {src="reduce.rb" region=sum dedent k=rule glyphs lines focus=2}
```

実行前のスタックは `[1, "+", 2]` です。

+++ {carry name=result}

還元後のスタックは `[3]` です。

---

<!-- {"key":"detail","skip":true} -->
# なぜ先に 1 を還元するのか

文法の左辺を E とします。数値 N は単独で E になれるので、入力の先頭から E + N の形を作れます。

---

<!-- {"key":"close"} -->
# どの規則が使えるか

入力から記号を1つ移すのが shift です。スタックの末尾が規則の右辺に一致すると、reduce で左辺の記号にまとめられます。
