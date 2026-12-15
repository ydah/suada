<!-- {"key":"parse","first_step":"start"} -->
# 1 + 2 をどう読むか

スタック　∅

残り入力　[1]{k=n1} [+]{k=op} [2]{k=n2} [` $ `]{k=end}

操作　最初の数値を見る

+++ {carry name=shift-one}

スタック　[1]{k=n1}

残り入力　[+]{k=op} [2]{k=n2} [` $ `]{k=end}

操作　1 を shift

+++ {carry name=reduce-one}

スタック　[E(1)]{k=e1}

残り入力　[+]{k=op} [2]{k=n2} [` $ `]{k=end}

操作　E → N で reduce

+++ {carry name=shift-plus}

スタック　[E(1)]{k=e1} [+]{k=op}

残り入力　[2]{k=n2} [` $ `]{k=end}

操作　+ を shift

+++ {carry name=shift-two}

スタック　[E(1)]{k=e1} [+]{k=op} [2]{k=n2}

残り入力　[` $ `]{k=end}

操作　2 を shift

+++ {carry name=reduce-sum}

スタック　[E(1+2)]{k=e2}

残り入力　[` $ `]{k=end}

操作　E → E + N で reduce

[suada-trace-cd26cf6cd388e182e2225610bd2d95315fd87e95b8338358a646368689c46b95]: #
