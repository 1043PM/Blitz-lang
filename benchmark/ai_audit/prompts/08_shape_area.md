# Prompt 08: Shape area (tagged union)

## Task

Define a tagged `union Shape` with two variants:
- `Circle(i64)` — payload is the radius
- `Square(i64)` — payload is the side length

Write a function `area_approx(s: Shape) -> i64` that returns:
- For Circle: `3 * radius * radius` (approximation of π·r²)
- For Square: `side * side`

In `main`, create one Circle(5) and one Square(4), call `area_approx` on each, print both.

## Expected output

```
75
16
```

## Constraints

- Must use `union` (Blitz's tagged union).
- Must use `match` to dispatch on the variant.
- Match must be exhaustive.
