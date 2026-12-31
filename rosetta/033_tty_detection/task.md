# Job report: a table for a person, JSON for a program

A command-line tool's output has two audiences. A person at a terminal wants
aligned columns and words; a program reading a pipe wants a stable,
machine-parseable format. Decide which one to print by asking whether
**standard output is a terminal** — not by a flag the caller has to remember.

The data is three jobs, in this order:

| name | seconds | succeeded |
|---|---|---|
| `build` | 42 | yes |
| `test` | 118 | yes |
| `deploy` | 7 | no |

Print one line per job.

- **When stdout is a terminal**: the name left-aligned in 10 columns, a space,
  the seconds right-aligned in 4 columns followed by `s`, two spaces, then `ok`
  or `FAILED` — for example `build        42s  ok`.
- **When stdout is not a terminal** (redirected to a file or a pipe): one JSON
  object per line with the keys `job`, `seconds` and `ok`, in that order, a
  JSON boolean for `ok`, formatted exactly as
  `{"job": "build", "seconds": 42, "ok": true}`.

The output below is checked with stdout redirected to a file, so it is the
**not-a-terminal** branch; that is the one this corpus pins. Both branches must
still be implemented.

## Output

```text
{"job": "build", "seconds": 42, "ok": true}
{"job": "test", "seconds": 118, "ok": true}
{"job": "deploy", "seconds": 7, "ok": false}
```
