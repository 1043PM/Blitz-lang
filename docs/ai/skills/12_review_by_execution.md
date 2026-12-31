# Skill: Reviewing a lifetime-model change by execution

**Goal:** decide by running programs whether a change to the lifetime model is safe and its
claims are true, and spend the brief on what is particular to the change.
**Applies to:** a pull request that moves a verdict of the lifetime model
(`src/lc_model*.blz`) or of the local rules beside it, reviewed by a fresh agent.

## What the kit does

[`tools/review_kit.py`](../../../tools/review_kit.py) is the part of every such review that does
not change from one pull request to the next. Each command runs itself through the heavy queue
under the memory cap, so a brief need not repeat either rule.

```
tools/review_kit.py setup <rev>                       # a compiler for a sha, a ref or a PR number, cached
tools/review_kit.py judge <dir> --base <rev> --pr <rev> [--inputs 4,5] [--json out.json]
tools/review_kit.py mutant <patch> <dir> --guard "<what it removes>" --pr <rev>
tools/review_kit.py cache                             # what is cached, most recently used first
```

- **The truth is the round's.** `judge` runs each `.blz` of `<dir>` with the lifetime family
  ablated under AddressSanitizer, by gcc and by clang, on stdin inputs 0 to 3 and any
  `--inputs`. It uses `tools/lc_model_convergence.py`'s `Truth`, so the ablation list and the
  unsafe kinds are the ones the convergence round reads. The kit's self-test fails if it carries
  a copy of either.
- **What `judge` prints.** One row per program: truth and kind, the base verdict, the PR verdict,
  and what each compiler says without `BLITZ_LC_MODEL` (`shipped`). A program whose verdict moved is marked. `NOT-JUDGED` is its
  own column, never counted as `REJECTED`.
- **How `judge` exits.** 1 on an UNSAFE program the PR accepts and the base does not
  (`✗ NEW HOLE`). Otherwise 3 when an UNSAFE program is accepted by both (`UNSAFE ACCEPTED BY
  BOTH`, on its own line): a finding, but not the PR's. 0 when neither.
- **`mutant`** applies `<patch>`, the removal of one guard, to the PR. The guard is load-bearing
  only when, without it, an UNSAFE program goes from a verdict that is not ACCEPTED to ACCEPTED.
  A move to or from no answer (a timeout, a crash, a verdict word the compiler stops printing)
  prints `MUTANT BROKE THE COMPILER` and shows nothing; neither does a move of SAFE programs
  alone. With no such move it prints `guard not shown load-bearing` and exits 2: a finding about
  the PR's tests, never a pass.
- **The cache.** Compilers live in `~/.cache/blitzc/<sha>`, keeping only `build/`,
  `std/` and `lib/`. At most six are kept, the least recently used dropped first; `cache
  --remove <entry>` or `cache --all` drops them by hand. A build that would leave the disk under
  10 GB free is refused. A `setup` of a cached commit answers at once, with no slot.
- **What it writes outside the cache.** Nothing but objects: origin's checkpoint and a pull
  request's head are fetched by id, with no ref and no `FETCH_HEAD`, into the repository the kit
  runs from.
- **What it cannot build.** A tree whose `std/` the checkpoint seed cannot compile, the
  bootstrap-dance case, is refused with that reason. Build that one with `./blitz.sh rebuild` in
  a worktree.

## The brief

The fixed part goes in as written. The rest is written by the director, the agent
that ordered the review, and stays free-form: it is where a
review is won.

```
You are an independent reviewer of PR #<N> in 1043PM/Blitz-lang, head <sha>. Read the body
(`gh pr view <N>`), the diff (`gh pr diff <N>`) and CLAUDE.md's Golden Rule #8. Report to the
director; do not post, push or label.

Setup: work in ~/.cache/blitz-review-<N>/ and write your programs there. Run every judgement
through tools/review_kit.py (docs/ai/skills/12_review_by_execution.md); it builds, caches and
caps for you. Anything else heavy goes through ~/.cache/blitz-heavy-run.sh under
`systemd-run --user --scope -q -p MemoryMax=4G -p MemorySwapMax=0`, one job of yours queued at a
time. Never pkill -f, never rm -rf a variable path.

What to establish:
<the risk, the shapes to attack, the claims to try to break: free-form>

Report: VERDICT (approve / changes requested), then numbered findings, each with its program's
path and the kit's row for it. Paste `judge`'s table for every program you wrote. Say what you
could not check.
```

**What the free part should hold.** The claims to break come from the description, as
[11_class_hunt.md](11_class_hunt.md) "The review side" lists them. The shapes to attack come
from the class the change touches. For each guard the change adds, say which mutant to run. The families of
`tools/lc_attack.py` go with every brief: one seed that no earlier review used, 600 programs of each family that
the change can reach.
