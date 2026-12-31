# Readings by position

A sensor log is a list of 64-bit integer readings. Reading an element by its
position has two forms: a **direct** read for a position the program knows is
valid, which stops the whole program (naming the line) if that is ever wrong,
and a **checked** read for a position that comes from outside, which returns
either the element or a failure the caller handles. The length of the list is
maintained by the list itself and can only be changed through its own
operations.

1. Build a list of eight readings, all `0`, then set the reading at position
   `i` to `i * i - 3 * i` for every position. Print `readings:` followed by
   ` <value>` for each reading, then a newline.
2. Using direct reads, print `peak <largest reading> at <its first position>`.
3. The queries `2, 7, 8, -1` are positions supplied from outside. For each,
   print `at(<q>) = <reading>`, or `at(<q>) = no reading` when the position is
   not valid.
4. Keep only the first five readings, then append `100`. Print
   `kept <length>, last <last reading>`.
5. Labels are strings; a string's bytes are read by position the same way. For
   the labels `alpha`, `b`, `` (empty): print `<label> starts with <its first
   byte as a number>`, or `<label> is empty` — using the checked form, since a
   label may be empty.
6. A checksum over the readings list, computed through the list's underlying
   memory as a performance-critical loop that skips the per-position check:
   `h = h * 31 + reading` for each reading, as unsigned 64-bit arithmetic
   modulo 2^64, starting from `h = 17`. Print `checksum <h>`.

## Output

```text
readings: 0 -2 -2 0 4 10 18 28
peak 28 at 7
at(2) = -2
at(7) = 28
at(8) = no reading
at(-1) = no reading
kept 6, last 100
alpha starts with 97
b starts with 98
 is empty
checksum 14497315500193
```
