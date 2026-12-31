# Prompt 10: Word count with HashMap

## Task

Write a function that takes a string of space-separated words and counts how many times each word appears. Use `HashMap<string, i64>` from `std/hashmap.blz` (or `StringMap` if that's the canonical Blitz name).

In `main`, count words in `"the quick brown fox the lazy dog the fox"` and print the count for `"the"` and `"fox"`.

## Expected output

```
3
2
```

## Constraints

- Must use a hash-map structure from stdlib (not a manual struct array).
- Must use string splitting from stdlib (not manual byte iteration).
