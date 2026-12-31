# result_origin — what an origin site on `Error` costs

<!-- UNVERIFIED -->

> This page has not been checked against the code yet.

The measurement behind R70 D3 (issue #227), recorded in
R79.

It compares two checkouts of the compiler: master, and the branch
`experiment/error-origin-site`, where every `Result_T` carries `const char* origin` (the
`<file>:<line>` its Error was constructed at) and `Fatal error propagating to main` prints it.

| file | what it is |
|---|---|
| `run.sh` | builds both sides, runs everything N times alternating, prints the summary table |
| `pstat.c` | user-space instructions and cycles of a command, from `perf_event_open` (what `perf stat -e instructions:u,cycles:u` reads) |
| `result_hot.blz` | one small function returning `Result<i64>`, called 400M times |
| `result_chain.blz` | a `Result<i64>` crossing four frames with `?` |
| `result_err.blz` | half the calls construct an Error and propagate it through two frames |

```bash
git worktree add ../blitz-base origin/master
git worktree add ../blitz-var  origin/experiment/error-origin-site
(cd ../blitz-base && ./blitz.sh rebuild)
(cd ../blitz-var  && ./blitz.sh rebuild)
benchmark/result_origin/run.sh ../blitz-base ../blitz-var 30 /tmp/result_origin
```

Each program is linked at `-O3` twice: `call`, with every `rb_*` function marked
`noinline, noipa` in the emitted C so each call really returns a `Result`, and `plain`, the
emitted C untouched. `RESULT_ORIGIN_CPU` picks the CPU the runs are pinned to (default 2).
Linux only (`perf_event_open`, `taskset`); `kernel.perf_event_paranoid` must be 2 or lower.
