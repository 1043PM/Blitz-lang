# Sum readings, with diagnostics kept off the result stream

A program's standard output is its **product**: another program may pipe it,
parse it or diff it against a known answer. Anything that is not the product —
progress notes, warnings about skipped input — must go to **standard error**,
so a consumer of stdout sees the result and nothing else.

Take the readings `12, -3, 30, 8, -1`, in that order. A negative reading is
invalid: skip it, and report it as a warning. Sum the valid readings.

Write these lines, in this order, to the stream named:

1. stderr: `progress: read 5 readings`
2. stderr, one per invalid reading in input order:
   `warning: skipping negative reading <value> at position <index>` (index
   counted from 0) — here `-3` at position `1` and `-1` at position `4`
3. stderr: `progress: done`
4. stdout: `readings: <count of all readings>`
5. stdout: `total: <sum of the valid readings>`

Only standard output is checked below; the stderr lines must not appear in it.

## Output

```text
readings: 5
total: 50
```
