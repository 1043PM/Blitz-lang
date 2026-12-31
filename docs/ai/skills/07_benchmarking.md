# Skill: Benchmarking Blitz

**Goal:** Produce measurements of Blitz itself that are *statistically valid* and reproducible.
**Applies to:** anything under `benchmark/` in this repository — adding a program, re-running one,
or quoting a number in a doc.

Comparisons with other languages (Rust, C, Python, JavaScript ports, their result tables and
runners) live in `1043PM/blitz-research`, under `benchmark/<name>/`. This repository keeps only the
`.blz` programs and the tools that measure Blitz alone.

## 1. Use a real benchmarking tool for time. Always.

**Mandatory:** use [`hyperfine`](https://github.com/sharkdp/hyperfine) for any timing claim.
**Never** time runs by hand with `time ./prog` and copy the number into a doc.

- Hyperfine runs warmups and multiple runs and reports mean ± σ; a single `time` call has
  ~10-100% noise on cold caches.
- It does outlier detection and warns about background load.
- It controls shell overhead consistently across commands.

If `hyperfine` is unavailable, *do not* fall back to `time`: install it (`apt install hyperfine`)
or stop and tell the user.

```bash
hyperfine --warmup 3 --runs 10 --command-name before './before' --command-name after './after'
```

- `--warmup 3` minimum; `--runs 10` minimum for a number you quote (`-r 3` only while iterating).
- `--command-name` on every command, so the table is readable.
- Build both sides the same way `blz run --release` builds (`-O3` plus `tools/cflags.sh`), and
  state the flags next to the number.

## 2. Memory and page faults: the C helper, not a Python fork

Hyperfine measures wall time. Peak RSS and page faults come from `wait4()` on the measured child,
but **the child must not be forked from Python.** Linux carries a process's peak RSS across `exec`,
so a program forked by a Python runner starts at the interpreter's resident size and every program
smaller than that reads as exactly the interpreter. Use the small C helper in
[`.github/scripts/bench.py`](../../../.github/scripts/bench.py) (it forks, execs and reports the
`wait4()` counters, with transparent huge pages off for the child). `benchmark/std_stress/run.py`
measures the same way.

- Use the helper for the memory and page-fault columns.
- The time column in the same table still comes from hyperfine.

## 3. The nightly regression gate

Master is measured every night by
[`.github/workflows/nightly-bench.yml`](../../../.github/workflows/nightly-bench.yml), whose logic
is [`bench.py`](../../../.github/scripts/bench.py): the compiler compiling itself (`src/main.blz`)
and every `benchmark/*/*.blz` that `tools/blz_corpus.sh` lists (`bench.py --list` prints them), each
built the way `blz run --release` builds, best of 3 runs. `k_nucleotide` reads the output of `fasta`;
`bench.py` writes that `input.txt` in its own work directory, so no input file is committed.

| Metric | Regression when it grows by more than | compared with |
|---|---|---|
| peak RSS (`rss_kb`) | 10%, and more than `NOISE_FLOOR` (464 KB) | the previous night, and the anchor |
| minor page faults (`minflt`) | 10% | the previous night, and the anchor |
| wall time (`wall_s`) | 25%, on 2 nights running; ignored below 0.05 s | the fastest of the 2 nights before — gated on a self-hosted runner only |

- **A night given away.** The machine has one runner, so a scheduled run ends at once when a pull
  request is labelled `merge-ready`: three nights at the most, and the fourth runs all the same
  ([`gives_way.sh`](../../../.github/scripts/gives_way.sh), the rule of every scheduled run that may
  hold the machine for half an hour; one that may hold it for longer asks while it works too).
  "The previous night" is the last whose results were kept. Asked for by hand
  (`gh workflow run nightly-bench.yml`), it always measures.
- **The anchor** is a counter's lowest value since it was last reported, carried in the kept
  results. A drift in steps under 10% adds up against it: the self-compile's peak RSS grew
  +20.8% from 2026-11-01 to 2026-12-10 without any single night reaching +10%.
- **The noise floor** is measured, not chosen: the largest night-to-night change one machine
  showed on programs whose code did not change. On the self-hosted runner a ~1.7 MB program's
  peak RSS swings by up to 464 KB (file-backed pages), +10% to +27% of it.
- **Wall time** on a machine other jobs share is slow on a busy night, and the next night it is
  not, so only a slowdown that lasts is a regression. GitHub's hosted runners are a pool of
  machines, so their wall times are reported and never gated.

[`bench_replay.py`](../../../.github/scripts/bench_replay.py) replays the rules over kept
`bench.json` results of one machine, night by night, and `--noise` derives the floor from them.
Re-derive the floor when the runner changes. A program that stops compiling is a regression too.
A regression opens or updates one issue labelled `benchmark`; explain it or fix it, never raise
a threshold or the floor to close it ([09_github.md](09_github.md)).

To check a change before it lands, run the same harness on a binary of each tree and compare all
three metrics, not wall time alone:

```bash
mkdir -p results
bash -c '. tools/cflags.sh && python3 .github/scripts/bench.py build/blitzc results/after.json results/before.json'
```

`bench.py` reads `BLZ_CSEM`/`BLZ_CSIZE` from the environment, hence `tools/cflags.sh`. The third
argument is the baseline a previous run wrote; without it the run only measures. It exits 3 when a
metric regressed.

## 4. Adding a benchmark

A program goes in `benchmark/<name>/<name>.blz`, never at `benchmark/` root and never in a sibling
`*_benchmark/` directory. It is picked up by the nightly automatically. Do not commit built
binaries or generated input (`.gitignore` refuses them).

## 5. Quoting a number in a doc

1. Confirm the machine is idle (`uptime` load < 0.5, no other heavy processes).
2. Pin the CPU governor to `performance` for absolute numbers.
3. Run hyperfine with `--runs 20` for the final number.
4. If a result looks too good (a trivial loop faster than expected by >10%), don't quote it: check
   the build flags, that the result is printed so the loop is not optimized away, and that the
   workload amortizes startup.
