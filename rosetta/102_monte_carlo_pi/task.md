# Monte Carlo estimate of pi

Rosetta Code task: *Monte Carlo methods* — estimate pi by random sampling, and
show the estimate for several sample counts.

## The random source

Use Marsaglia's xorshift64 generator on an unsigned 64-bit state `s`: each step
does `s ^= s << 13; s ^= s >> 7; s ^= s << 17` (logical shifts, bits shifted out
are discarded) and returns the new `s`. A dart is two consecutive outputs, each
masked to its low 16 bits, giving integer coordinates x and y in [0, 65535]. The
dart is inside the quarter circle when `x² + y² <= 65535²`. The estimate is
`4 * inside / darts`.

## The runs

1. **Sequential.** For 1000, 10000, 100000 and 1000000 darts, each run starting
   a fresh generator from the seed 88172645463325252, print
   `<darts right-aligned in 8 columns> darts: pi ~ <estimate to 4 decimals>`.
2. **Parallel.** Start four concurrent workers, each with its own generator
   (seeds 11, 22, 33 and 44) and 250000 darts, sharing no state. Each sends its
   inside-count back to the main program over a channel; the main program sums
   the four counts — the workers may finish in any order — and prints
   `4 workers x 250000 darts: pi ~ <estimate to 4 decimals>`.

## Output

```text
    1000 darts: pi ~ 3.1640
   10000 darts: pi ~ 3.1456
  100000 darts: pi ~ 3.1366
 1000000 darts: pi ~ 3.1423
4 workers x 250000 darts: pi ~ 3.1435
```
