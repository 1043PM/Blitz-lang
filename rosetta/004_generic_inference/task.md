# Controller error report

A controller receives signed error readings (setpoint minus measurement), in
this order: `3`, `-12`, `45`, `-130`, `80`.

Use the standard library's absolute-value, minimum, maximum and clamp
operations — each written once for any number type — rather than writing
integer-specific versions, and do not restate the number type at a call where
the surrounding code already says it.

For each reading `e`, print one line:

`error <e>: magnitude <|e|>, correction <c>`

where `c` is `e` limited to the actuator's range `-50 .. 50` (inclusive). `e` is
right-aligned in 4 characters, the magnitude in 3, and the correction in 3.

Then print:

- `largest magnitude: <n>` — the largest `|e|` seen (starting from 0);
- `lowest reading: <n>` — the smallest `e`;
- `widest step: <n>` — the distance `|a - b|` between the fourth and fifth
  readings;
- the distance between the second and first readings, as a bare number;
- `drift: <d>` — the absolute value of the fractional drift `-2.75`, to two
  decimal places.

## Output

```text
error    3: magnitude   3, correction   3
error  -12: magnitude  12, correction -12
error   45: magnitude  45, correction  45
error -130: magnitude 130, correction -50
error   80: magnitude  80, correction  50
largest magnitude: 130
lowest reading: -130
widest step: 210
15
drift: 2.75
```
