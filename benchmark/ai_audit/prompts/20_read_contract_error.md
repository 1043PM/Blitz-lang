# Prompt 20: Read a contract violation error

## Task

Write a function `withdraw(balance: i64, amount: i64) -> Result<i64>` with:
- `require amount > 0`
- `require balance >= amount`
- `ensure result < balance` (the returned new balance is strictly less than the original)
- Body: `return Ok<i64>(balance - amount)`

In `main`, call `withdraw(100, 30)` and print the resulting balance via `?`.

The point is that the function should compile, the contracts should fire correctly at runtime, and the AI should produce idiomatic Blitz contract code without confusion about `result` vs `__blitz_result`, return type wrapping, etc.

## Expected output

```
70
```

## Constraints

- Must use `require` and `ensure` clauses.
- Must return `Result<i64>` (contracts force this — Phase I.4 finding).
- Must use `?` in `main` to unwrap.
- `result` keyword in `ensure` refers to the unwrapped success value.
