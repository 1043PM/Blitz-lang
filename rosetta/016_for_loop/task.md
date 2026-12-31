# Counting loops and a week of temperatures

1. Write **sum_range(lo, hi)**: the sum of the integers from `lo` up to but
   **not including** `hi`; an empty range sums to 0. Print it for
   `0 .. 10`, `1 .. 11` and `5 .. 5` as `sum <lo> .. <hi> = <sum>`.
2. Keep two parallel lists: day names `mon tue wed thu fri` and temperatures
   `18 21 17 24 20` (whole degrees Celsius). Visit every position exactly once,
   in order, printing `day <index>: <name> <temp> C` (indices start at 0).
   Then print the warmest day — the first one with the highest temperature —
   as `warmest: <name> (<temp> C)`, and the integer mean (rounded toward zero)
   as `mean: <mean> C over <count> days`.
3. Print `rows of a triangle:` and then rows 1 through 4, row `r` being `r`
   asterisks.

## Output

```text
sum 0 .. 10 = 45
sum 1 .. 11 = 55
sum 5 .. 5 = 0
day 0: mon 18 C
day 1: tue 21 C
day 2: wed 17 C
day 3: thu 24 C
day 4: fri 20 C
warmest: thu (24 C)
mean: 20 C over 5 days
rows of a triangle:
*
**
***
****
```
