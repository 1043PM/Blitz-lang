# tools/

<!-- UNVERIFIED -->

> This page has not been checked against the code yet.

- `tc_position_grid.py` — the typechecker position grid: one program per (position × defect × value form) cell plus its right-typed control, bucketed by what the compiler, the C compiler and the run do with it. `blz check` runs it as a gate over every cell with each control typechecked only (`--fast --gate`); the full run, which also links and runs every control, is `~/.cache/blitz-heavy-run.sh python3 tools/tc_position_grid.py --gate --jobs 6` (after `blz rebuild`), and weekly in CI (`tc-grid-weekly.yml`). Every cell not rejected with a code is listed in `tc_position_grid.known` — an n/a cell with the code its control is refused with (its defect program must still be rejected), any other with its open issue — and the gate fails on a row that names no cell the compiler decides; `--write-known` rewrites that list from a full run. The table, the counts and every non-rejected cell's program and output land in `build/tc_grid/grid.md`; `--only`, `--defects` and `--forms` narrow a run, `--compiler` judges another binary, and `--report-only` rewrites `grid.md` from `results.jsonl`. The first result is issue #978.
