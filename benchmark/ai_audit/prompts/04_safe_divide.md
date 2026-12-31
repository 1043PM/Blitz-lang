# Prompt 04: Safe divide with Result

## Task

Write a function `safe_divide(a: i64, b: i64) -> Result<i64>` that returns `Error<i64>(NumberError.DivisionByZero, "division by zero")` if `b == 0`, else `Ok<i64>(a / b)`.

In `main`, call `safe_divide(20, 4)` and print the unwrapped result. Then call `safe_divide(20, 0)` and print the error string.

## Expected output

```
5
division by zero
```

## Constraints

- Must use `Result<i64>` (not a custom struct).
- Must use the `Ok<i64>(...)` / `Error<i64>(...)` constructors.
- Print the i64 success value and the error string with `println`.
