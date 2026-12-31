# Test outcomes

A test run produces one **outcome** per test, and an outcome is exactly one of
three kinds:

- **passed**, carrying how long the test took in milliseconds;
- **failed**, carrying the failure message;
- **skipped**, carrying nothing.

Represent an outcome as a single type in which the kind and its data are set
together when the value is made, so that no outcome can ever hold one kind's
label with another kind's data (a "skipped" outcome with a duration, a "passed"
one with a message).

Record these four tests, in this order:

| test | outcome |
|---|---|
| `parse` | passed, 12 ms |
| `typecheck` | failed, message `expected i64, got string` |
| `network` | skipped |
| `codegen` | passed, 40 ms |

Print one line per test:

- passed: `<name>: passed in <ms> ms`
- failed: `<name>: FAILED (<message>)`
- skipped: `<name>: skipped`

Then count how many outcomes are of the "passed" kind — asking only for the
kind, without reading any data — and print `<passed> of <total> passed`.

## Output

```text
parse: passed in 12 ms
typecheck: FAILED (expected i64, got string)
network: skipped
codegen: passed in 40 ms
2 of 4 passed
```
