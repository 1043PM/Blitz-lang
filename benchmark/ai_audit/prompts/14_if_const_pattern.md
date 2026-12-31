# Prompt 14: `if const` pattern binding

## Task

Define a tagged union `Maybe { Some(i64), None }`. Write a function `describe(m: Maybe)` that:
- If `Maybe.Some(n)`, prints `"got " + n` (use any string method)
- If `Maybe.None`, prints `"empty"`

Use `if const Maybe.Some(n) = m ... else ... end` (Phase I.3), NOT `match`.

In `main`, call `describe(Maybe.Some(7))` (or whatever the canonical instantiation is) and `describe(Maybe.None)`.

## Expected output

```
got 7
empty
```

## Constraints

- Must use `if const Maybe.Some(n) = m`, not `match`.
- This exercises the parse-time desugar of `if const` to `MatchStmt`.
