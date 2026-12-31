# Prompt 03: Point + distance

## Task

Define a `Point` struct with `x: i64` and `y: i64` fields. Write a function `distance_squared(a: *Point, b: *Point) -> i64` that returns `(a.x - b.x)^2 + (a.y - b.y)^2`.

In `main`, create two points `(0, 0)` and `(3, 4)`, call `distance_squared`, print the result.

## Expected output

```
25
```

## Constraints

- The function must take pointers to Point, not Point values.
- Use the `*` operator for multiplication, not a `pow` function.
