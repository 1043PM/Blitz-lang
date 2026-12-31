# Calling a C library

Use functions of the platform's C libraries instead of writing them yourself:
the cube root from the C math library (`cbrt`), the absolute value of a 64-bit
integer from the C standard library (`llabs`), and the C standard library's
pseudo-random generator (`srand` to seed it, `rand` to draw a number).

Print the cube root of 27, and the cube root of 2 rounded to four decimal
places. Print the absolute value of -42. Then seed the generator with 7, draw
one number, seed it with 7 again, draw another, and print whether the two
draws are equal.

## Output

```text
cbrt(27) = 3
cbrt(2) = 1.2599
|-42| = 42
same seed, same first number: true
```
