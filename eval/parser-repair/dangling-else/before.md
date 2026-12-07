---
notes: staged
---
<!-- {"key":"dangling-else"} -->
# Which if gets the else?

```php {lines focus=4}
if ($ready)
    if ($allowed)
        start();
    else
        stop();
```

<!-- Ask the audience which condition owns the else. -->

+++ {carry}

```php {lines focus=12}
if ($ready) {
    if ($allowed) {
        start();
    } else {
        stop();
    }
}
```

<!-- Point out that the else belongs to the nearest unmatched if. -->
