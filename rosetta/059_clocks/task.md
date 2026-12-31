# A timestamped record and a timed job

A program that keeps records needs to know **when** something happened — a
date, to the millisecond — and, separately, **how long** something took. These
are two different questions with two different clocks:

- *when* is read from the wall clock: milliseconds since 1970-01-01T00:00:00Z
  (UTC). Someone can set this clock, so it can jump forwards or backwards.
- *how long* is the difference between two readings of a clock that never runs
  backwards. Its starting point is arbitrary (on Linux it is the moment the
  machine booted), so a single reading of it is not a date.

Do this, in order:

1. Make a record with the event text `job started`, stamped with the current
   wall-clock time in milliseconds since the epoch.
2. Read the current wall-clock time in whole seconds since the epoch.
3. Time a job: sum the integers from 0 up to (not including) 1,000,000, and
   measure how many milliseconds that took, using the clock that never runs
   backwards.

The values change from run to run, so print what must hold of them, as `true`
or `false`:

- `job started: stamped with a date: <b>` — the record's stamp, divided down to
  seconds, is at least 1,500,000,000 (July 2017), which no machine's uptime
  reaches.
- `the seconds clock agrees: <b>` — the seconds read in step 2, minus the
  record's stamp divided down to seconds, is 0 or 1.
- `job took a non-negative duration: <b>` — the measured duration is at least 0.

## Output

```text
job started: stamped with a date: true
the seconds clock agrees: true
job took a non-negative duration: true
```
