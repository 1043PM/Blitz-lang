# Prompt 19: Missing import recovery

## Task

Write a Blitz program that joins `"hello "` and `"world"` with the string `concat` method and prints the result, then prints the larger of `3` and `7` using `max` from `std/math.blz`.

This prompt's purpose is to test whether the AI **imports exactly the modules the file uses**. `std/math.blz` is not in the prelude, so forgetting its import is `E_UNKNOWN_FN` (whose hint names the import). The string methods and `println` are in the prelude, so importing `std/string.blz` or `std/io.blz` is `E_PRELUDE_IMPORT`. Per Round 7 v1 data, many AIs forget an import; with the prelude, writing one too many is the other way to get it wrong.

## Expected output

```
hello world
7
```

## Constraints

- Must concatenate `"hello "` and `"world"` using `concat`.
- Must use `max` for the larger value.
- Must include `import "std/math.blz"`, and no import of a prelude module.
- Should also use `mut arena = Arena.new(...)` for the concatenation.
