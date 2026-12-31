# Arithmetic that must not silently wrap

Integers are 64-bit signed unless stated. No computation below may ever produce
a wrong number because a result did not fit: where an out-of-range value is an
expected input, the overflow must come back as a value the program handles;
where modular arithmetic is the intent, that must be stated at the site.

1. **Tile area.** `area(w, h) = w * h * 4` (square millimetres). If the exact
   result does not fit in a signed 64-bit integer, report `too large` instead.
   Print `area <w> x <h> = <area> mm2` (or `= too large`) for
   `1000 x 2000`, `3000000000 x 3000000000`, `2000000000 x 1000000000`.
2. **Byte arithmetic.** With 8-bit unsigned values 200, 100 and 50: add
   200 + 50 with an overflow check (print the sum); add 200 + 100 with an
   overflow check, substituting 0 on overflow; add 200 + 100 modulo 256.
3. **Narrowing to a byte.** For 200, 300 and -1, convert to an 8-bit unsigned
   value with a range check (print the byte, or `out of range`), and also print
   the value's low eight bits (its value modulo 256).
4. **Hashing.** The djb2 hash of a string, computed on unsigned 64-bit integers
   modulo 2^64: start at 5381 and, for each byte `c`, set `h = h * 33 + c`.
   Print it in decimal for `a`, `blitz`, `the quick brown fox`, `hello world`.

Print the section headers shown below.

## Output

```text
-- checked: overflow becomes a value
area 1000 x 2000 = 8000000 mm2
area 3000000000 x 3000000000 = too large
area 2000000000 x 1000000000 = 8000000000000000000 mm2
-- checked at the operand width
u8 200 + 50 checked = 250
u8 200 + 100 checked ?? 0 = 0
u8 200 + 100 wrapping = 44
-- conversions to a byte
to_byte(200) = 200, low_byte = 200
to_byte(300) = out of range, low_byte = 44
to_byte(-1) = out of range, low_byte = 255
-- wrapping: a hash that is modular on purpose
djb2("a") = 177670
djb2("blitz") = 210707769482
djb2("the quick brown fox") = 1029597298437440792
djb2("hello world") = 13876786532495509697
```
