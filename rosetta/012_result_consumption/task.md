# Averages that can fail

A function **average(total, count)** receives both numbers as text. It must
parse each as a decimal integer and return `total / count` (integer division).
Three things can go wrong, and each must reach the caller as a value carrying
its original message — never a crash and never a made-up number:

- a field that is empty (`empty string`);
- a field containing a non-digit (`invalid character`);
- a count of zero (`division by zero`).

The first failure must be returned to the caller unchanged; `average` itself
adds nothing to it.

A second operation, **record(log, value)**, appends a successful average to a
log. It hands nothing back, so a caller may call it as a plain statement.

The main program does four things:

1. For each input pair, handles **both** outcomes: on success it records the
   value and prints `average("<total>", "<count>") = <value>`; on failure it
   prints `average("<total>", "<count>") failed: <message>`. The pairs, in
   order: `"90"`/`"3"`, `"90"`/`"0"`, `"9x"`/`"3"`, `""`/`"3"`, `"250"`/`"5"`.
2. Computes `average("90", "0")` and `average("84", "2")` with a default of
   `-1` substituted for any failure, printing
   `average("<total>", "<count>") ?? -1 = <value>`.
3. Computes `average("90", "0")` once more for an outcome that does not
   matter, discards it **explicitly**, and prints
   `average("90", "0") was discarded`.
4. Prints how many averages were recorded and lists them as `  #<i>: <value>`.

Section headers are printed as shown below. Silently discarding a fallible
result — calling `average` and ignoring what it returned, or storing it and
never looking at it — must be impossible; discarding one deliberately must be
visible in the code.

## Output

```text
-- match: both outcomes
average("90", "3") = 30
average("90", "0") failed: division by zero
average("9x", "3") failed: invalid character
average("", "3") failed: empty string
average("250", "5") = 50
-- ??: a default instead of the error
average("90", "0") ?? -1 = -1
average("84", "2") ?? -1 = 42
-- _ =: an outcome discarded on purpose
average("90", "0") was discarded
-- recorded 2 successful averages
  #0: 30
  #1: 50
```
