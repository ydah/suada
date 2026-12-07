<!-- {"key":"tokens"} -->
# From PHP source to tokens

```php
echo 12 + 7;
```

+++ {keep}

- `echo` becomes `T_ECHO`.
- `12` and `7` become `T_LNUMBER` tokens.
- `+` and `;` are punctuation tokens.
