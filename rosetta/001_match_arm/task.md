# Shapes and their areas

Represent a shape as exactly one of three kinds — a **circle** carrying its
radius, a **square** carrying its side, or a **point** carrying nothing — as a
single type whose kind and data cannot disagree.

Write two functions that each inspect a shape by its kind and must handle every
kind (adding a fourth kind later must make them fail to compile until they
handle it):

- **area** — `3 * r * r` for a circle (pi approximated as 3, so the arithmetic
  stays in integers), `side * side` for a square, `0` for a point;
- **describe** — the kind's name: `circle`, `square` or `point`.

Build the list circle of radius 5, square of side 4, point, and print one line
per shape: `<name>: area <area>`.

## Output

```text
circle: area 75
square: area 16
point: area 0
```
