# A geometry module with a public API and private helpers

Split a program into a **module** and a program that uses it, where the module
decides what it exports. The module lives in its own subdirectory and spans
**two source files**; the files of the module may share internal helpers with
each other, but code outside the module may use only what the module explicitly
exports. Using a non-exported helper from outside, or exporting a function whose
parameter or result type is not itself exported, must be rejected when the
program is built.

The module, `geometry`, exports:

- a **rectangle** type with integer width and height;
- a constructor that fails with `sides must be positive` unless both sides are
  greater than zero;
- **area** — width times height, failing rather than wrapping on overflow;
- **label** — `<w>x<h> square` when the sides are equal, `<w>x<h> rectangle`
  otherwise;
- **scaled(k)** — (in the module's second file) the rectangle with both sides
  multiplied by `k`, failing with `scale factor must be positive` unless `k > 0`.

The positivity check is an internal helper used by both module files and is
**not** exported.

The program, outside the module, handles the sizes 3x4, 5x5 and 0x2 in that
order. For each valid rectangle it prints `<label>: area <area>`, then scales it
by 3 and prints `  scaled x3: <label>: area <area>`; for an invalid one it
prints `<w>x<h> rejected: <message>`. Finally it prints
`total scaled area: <sum of the scaled areas>`.

## Output

```text
3x4 rectangle: area 12
  scaled x3: 9x12 rectangle: area 108
5x5 square: area 25
  scaled x3: 15x15 square: area 225
0x2 rejected: sides must be positive
total scaled area: 333
```
