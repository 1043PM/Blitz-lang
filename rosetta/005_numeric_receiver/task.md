# Distance from a base station

A base station stands at grid point (0, 0). Three sites are surveyed, in this
order:

| site | x | y |
|---|---|---|
| north | 0 | 3 |
| east | 4 | -2 |
| far | -9 | 7 |

For each site compute:

- **blocks** — the grid (walking) distance `|x| + |y|`, an integer;
- **straight** — the straight-line distance `sqrt(x² + y²)` in km, computed from
  the integer `x² + y²` converted to a floating-point number;
- **rounded** — `straight` rounded to the nearest whole number;
- **bars** — signal strength `8 - blocks`, limited to the range `0 .. 5`.

Every operation applies to one number (absolute value, conversion, square root,
rounding, limiting to a range); express each as an operation on that number,
not through a separate math namespace.

Print one line per site:

`<name>: <blocks> blocks, <straight> km straight, rounded <rounded>, <bars> bars`

with `straight` to three decimal places and `rounded` printed without a
fractional part.

## Output

```text
north: 3 blocks, 3.000 km straight, rounded 3, 5 bars
east: 6 blocks, 4.472 km straight, rounded 4, 2 bars
far: 16 blocks, 11.402 km straight, rounded 11, 0 bars
```
