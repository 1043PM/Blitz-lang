# Prompt 12: `??` chain on Result

## Task

Write three functions `try_a()`, `try_b()`, `try_c()` each returning `Result<i64>`. `try_a` and `try_b` return `Error<i64>(SourceError.AFailed, "…")` and `Error<i64>(SourceError.BFailed, "…")`, two kinds of an `enum` you declare; `try_c` returns `Ok<i64>(42)`.

In `main`, use the `??` operator to chain them: take whichever succeeds first, fallback to `-1`. Print the result.

## Expected output

```
42
```

## Constraints

- Use the `??` operator (Phase I.1), not nested `match` or `if`.
- Chain them in one expression, unparenthesized: `try_a() ?? try_b() ?? try_c() ?? -1`.
- This exercises the user-defined-fn-returning-Result codegen path (Phase I FnReturnRegistry).
