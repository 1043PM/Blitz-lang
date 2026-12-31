# Comparing and combining values of different kinds

Operators such as `+`, `>`, `==` and `and` are meant for plain numbers and
booleans. Every other kind of value — text, a record, a value that is one of
several alternatives — must be compared or combined through an operation that
says what it does, so that nothing is ever compared by accident (for example by
address instead of by content).

Write a program that prints ten labelled lines:

1. For the integers 7 and 5: their sum, their product, and whether 7 is greater
   than 5.
2. The floating-point quotient `7.0 / 2.0`.
3. `true and false` and `true or false`.
4. Whether the text `alpha` is equal, by content, to `alpha`.
5. and 6. Where `alpha` sorts relative to `beta`, and `beta` relative to
   `alpha`, by a three-way byte-wise comparison whose sign gives the answer
   (`before`, `after`, or `the same as`).
7. `alpha` and `beta` joined with a `-` between them.
8. and 9. Whether the point (1, 2) equals the point (1, 2), and whether it
   equals (2, 1). Two points are equal when every coordinate is equal.
10. The total of three sensor readings, where a reading is either a temperature
    in degrees Celsius or missing, and a missing reading counts as 0: 21,
    missing, 17. The kind of a reading and its temperature must be read
    together, so a missing reading can never be mistaken for a temperature.

Booleans print as `true` / `false`; the quotient prints as `3.5`.

## Output

```text
numbers: 7 + 5 = 12, 7 * 5 = 35, 7 > 5 is true
floats:  7.0 / 2.0 = 3.5
bools:   true and false is false, true or false is true
strings: alpha eq alpha is true
strings: alpha sorts before beta
strings: beta sorts after alpha
strings: joined is alpha-beta
points:  (1, 2) equals (1, 2) is true
points:  (1, 2) equals (2, 1) is false
readings: 21 + missing + 17 = 38
```
