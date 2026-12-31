# Prompt 11: F-string with format specifier

## Task

Use Blitz f-strings to format a line that right-aligns a number to width 5. Given `name = "Alyx"` and `age = 42`, produce a string with `name` left-aligned to width 8, then `age` right-aligned to width 5, separated by `|`.

In `main`, print the result.

## Expected output

```
Alyx    |   42
```

## Constraints

- Must use the f-string `{expr:>N}` and `{expr:<N}` form (Phase I.4).
- Must NOT use manual StringBuilder calls.
