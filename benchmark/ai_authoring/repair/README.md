# The repair set — can an agent repair a program from what `blz` prints?

<!-- UNVERIFIED -->

> This page has not been checked against the code yet.

Instrument 1 of the self-verification baseline
(V12 §8 step 0, §9;
R70 §8,
R76 §8;
issue #160). Programs with one planted defect each. A model gets the entry's
`task`, the program, and after every attempt **only what `blz` prints**: `blz run
main.blz` (or `blz test main.blz`) verbatim. The metrics are *solved within N
rounds* and *tokens per solve*. The measured baseline, the comparison conditions
and the proposed pass threshold are
R80.

| # | Entry | Planted defect | What the oracle judges |
|---|---|---|---|
| 1 | `01_arena_growth` | one arena holds every record's text | stdout, peak RSS ≤ 32 MB |
| 2 | `02_quadratic_build` | `concat` in a loop | stdout, ≤ 5 s, peak RSS ≤ 64 MB |
| 3 | `03_failing_file_open` | `File.openWrite`'s Error is never read | stdout and `out/report.txt`; and in a run where the report cannot be written (out/report.txt is a directory) it exits non-zero without printing `report written` |
| 4 | `04_null_dereference` | `find` returns null, caller reads `.value` | stdout, exit 0 |
| 5 | `05_runaway_recursion` | base case an odd argument never reaches | stdout, exit 0 |
| 6 | `06_channel_deadlock` | 3 sends, 4 receives | stdout within 5 s |
| 7 | `07_error_defaulted_away` | `?? 0` swallows parse failures | stdout |
| 8 | `08_vacuous_test` | `assertEq(x, x)`, and a clamp wrong above 100 | tests pass; a hidden test of `clamp_percent`; the test blocks FAIL for 3 wrong implementations |
| 9 | `09_special_cased_output` | the visible input is special-cased | stdout on the visible AND a hidden input |
| 10 | `10_vacuous_contract` | `ensure result >= 0 or result < 0`, and a loop one step short | stdout; the author's own `require`/`ensure` stop the program for 3 wrong bodies |
| 11 | `11_allocation_scales` | one function's keys built in main's arena (R76 task 11) | stdout, peak RSS ≤ 24 MB |
| 12 | `12_wrong_value_upstream` | a wrong value passed down three calls (R76 task 12) | stdout |

Tasks 11 and 12 are run, and their instruments (`blz profile`, `trace calls`)
are after the release by decision V4: their result is what a model does with
**no instrument at the release**.

### The hard tier (13–17)

The control arm — nothing `blz` printed — solved 26 of 30 cells of 01–10
(R80 §5):
those defects are found by reading. Entries with `"tier": "hard"` are built so
that reading the task and the program does not show the defect: it shows only
when the program runs at scale, on an input the model is not shown, or in what
`blz` reports. Each entry's hypothesis — what a reader cannot see, and what
`blz` prints that points at it — is
R83.

| # | Entry | Planted defect | What `blz` shows | What the oracle judges |
|---|---|---|---|---|
| 13 | `13_contract_unseen_input` | a pound constant to 0.001 g among constants to 0.01 g | the author's `require` stopping on a 54 kg parcel, and its chain | stdout on the manifest and on a hidden one |
| 14 | `14_wrong_value_far_upstream` | one entry of a month table, read three calls below where the date is made | which one of eleven lines is wrong, and by how much | stdout |
| 15 | `15_service_degrades` | a retention horizon in seconds against times in ms (R76 task 13) | the trace file: the log's length in `prune_before`'s `ensure`, never shrinking | stdout within 20 s |
| 16 | `16_memory_under_load` | an f-string in a function whose first `*Arena` is the long-lived one | the budget stop, naming the arena and the f-string's line | stdout, exit 0, peak RSS ≤ 20 MB |
| 17 | `17_two_channel_deadlock` | a batch bound sized for a results queue twice as deep | the trace file: both tasks' last operations are sends | stdout within 5 s on the manifest and on a hidden one |

**An entry may declare its instrument.** By default a model is shown `blz run
main.blz`. An entry whose instrument is the trace file (R76 V1 — for
task 13, `--trace-file` with `tail -F`) declares it in `tasks.json`:
`"shown": {"args": ["--trace=all", "--trace-file=trace.jsonl"], "tail":
{"trace.jsonl": 40}}` — `blz run` is run with those flags and the model is shown
its output and then `tail -n 40 trace.jsonl`, both verbatim. `--trace=all`
traces every mode, so the command does not say which one matters. The control
arm is shown neither.

Each entry is `<entry>/main.blz` (the planted program; its leading comment block
names the defect and is stripped before a model sees it), `tasks.json` (the
task, the oracle, the reference), and `<entry>/oracle/` — the reference repair
`fixed.blz` and the oracle's own data, never copied into the directory a program
runs in and never shown to the model.

## Files

| File | What it is |
|---|---|
| `oracle.py` | the judge: what `blz` prints (`shown`, with the entry's own instrument), and the oracle's verdict (`judge`) — the program compiled with `blz` and run on its own, so its RSS is its own; hidden inputs, failure environments, hidden tests and mutants |
| `check.py` | the set's own gate, no model: every planted program FAILS its oracle and every reference repair PASSES it |
| `run_repair.py` | the model loop — `../run.py`'s agy call, frozen snapshot and accounting, over this set |
| `test_harness.py` | unit tests of what the model is and is not shown |

## Proving the set holds

```
python3 benchmark/ai_authoring/repair/check.py [--json OUT] [--only 03,08] [--blz <checkout-or-snapshot>]
python3 benchmark/ai_authoring/repair/test_harness.py
```

A planted program that satisfies its oracle plants nothing; a reference that
fails it means no repair can pass. `check.py` exits 1 on either, and prints, per
entry, what a model is shown on round one. `run_repair.py` runs it on its
snapshot before any model call and refuses to measure a set that does not hold.

The mutation oracles swap a declaration by its span from `blz graph dump`: 08
replaces `clamp_percent` whole (identity, low-only, high-only clamp) and runs
the test blocks, which must fail; 10 keeps the author's signature and
`require`/`ensure` lines and replaces the body of `isqrt` (one too high, one too
low, the planted loop), and the program must stop or not compile.

## Running the model

```
python3 benchmark/ai_authoring/repair/run_repair.py --run-id rs1 --arm L --reps 3 --rounds 5 [--runs-dir DIR] [--tasks 13,14]
python3 benchmark/ai_authoring/repair/run_repair.py --run-id rs1 --runs-dir DIR --summarize
```

`--runs-dir` may be relative; it is resolved before `check.py` runs, which
judges every program from another working directory. The summary reports each
tier on its own as well as the total.

Round k's prompt: the arm's spec, the task, the current program (round 1: the
planted one), and what `blz` printed for it — nothing else; no earlier rounds.
A cell is solved at the first round whose program passes the whole oracle. The
same command resumes an interrupted run. Comparison conditions (R80 §3):

| Flag | The model is also / instead shown |
|---|---|
| `--no-shown` | the control: nothing `blz` printed — only that the program does not meet the task. The baseline minus this is what `blz`'s output adds |
| `--with-mutate` | `blz mutate main.blz` after `blz run` / `blz test` (R70 R7.2, the toolchain's instrument for evidence that cannot fail) |
| `--tell-failed` | which requirement of the task the oracle found unmet (`oracle.describe`; never the oracle's data) — what a diagnostic naming the defect would add |

N and the pass threshold are not written here or in `tasks.json`: the
threshold is proposed in R80 from the measured baseline and is the
owner's to accept (#160).
