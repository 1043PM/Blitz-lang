# Prompt 09: Factorial with contracts

## Task

Write a function `factorial(n: i64) -> i64` with:
- A `require` precondition: `n >= 0`
- An `ensure` postcondition: `result > 0`
- Recursive implementation: `factorial(0) = 1`, `factorial(n) = n * factorial(n - 1)`

In `main`, call `factorial(5)` and print the result.

## Expected output

```
120
```

## Constraints

- Must include both `require` and `ensure` clauses.
- The function returns `i64` directly (NOT `Result<i64>`) — the contract violations should generate Result_i64 internally per Blitz's automagic-void/contract semantics, OR the function should be declared with whatever return type makes contracts work.
- If contracts force `Result<i64>`, use `?` to unwrap in main.
