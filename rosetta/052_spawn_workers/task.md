# Parallel sum of squares

Compute the sum of the squares of 1 to 100 with four worker threads. Worker
`w` (0 to 3) handles the 25 numbers from `1 + 25w` to `25 + 25w` and sends back
one result message holding its id, its first and last number, and its partial
sum. The main thread starts all four, collects the four messages, and prints
them.

Workers must not share any variable with the thread that starts them: each
receives what it needs — including its id and the channel to send on — as
arguments at the moment it is started. The messages arrive in whatever order
the threads finish, so the output must be made independent of that order: the
collected results are sorted by worker id before anything is printed. The
results are kept in memory separate from the memory used by the threads and
the channel, which is released (waiting for every thread to finish) before the
results are printed.

Print one line per worker, in id order,
`worker <w>: squares of <first>..<last> sum to <sum>`, then `total: <sum of all>`.

## Output

```text
worker 0: squares of 1..25 sum to 5525
worker 1: squares of 26..50 sum to 37400
worker 2: squares of 51..75 sum to 100525
worker 3: squares of 76..100 sum to 194900
total: 338350
```
