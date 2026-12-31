# Prompt 05: Parse and double (Result chain)

## Task

Write a function `parse_and_double(s: string) -> Result<i64>` that parses `s` as an integer (use `String_toInt` or equivalent from std), then doubles it. If parsing fails, propagate the error.

In `main`, call it with `"21"` and print the result, then with `"abc"` and print the error.

## Expected output

```
42
invalid character
```

(The expected error string `invalid character` matches the canonical `String_toInt` stdlib error for a non-digit character. Other stdlib parse errors are `empty string` / `no digits found`.)

## Constraints

- Use the `?` operator to propagate the parse error.
- The doubling is `x * 2`.
