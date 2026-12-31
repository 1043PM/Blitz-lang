# Prompt 17: `performs stdio` effect annotation

## Task

Write two functions:
- `compute(x: i64) -> i64` — a PURE function (no effects). Returns `x * 2`.
- `log_and_compute(x: i64) -> Result<i64> performs stdio` — prints `x` with `println(x)`, then calls `Stdout.flush()` (which is `performs stdio` and returns `Result<void>`) so the log line is out before the computation, then returns `compute(x)`.

In `main`, demonstrate that calling `log_and_compute(5)` works and print its result, with `allow stdio` at the file level (or wherever the canonical form requires it).

## Expected output

```
5
10
```

## Constraints

- Must use `performs stdio` annotation on the impure function.
- The pure function must NOT have a `performs` annotation.
- The file must declare `allow stdio` at module level (Phase B effect system).
