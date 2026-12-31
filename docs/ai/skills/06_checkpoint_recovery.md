# Skill 06: Checkpoint & Recovery

Blitz is self-hosted: the compiler compiles itself. If the binary breaks, you can't compile anything. This skill documents the safety net.

## How Checkpoints Work

Every successful `./blitz.sh rebuild` (self-compile + link + **all tests pass**) runs the checkpoint step, which:

1. **Verifies the candidate binary FIRST (the gate)**: the freshly linked `build/blitzc` must self-compile `src/main.blz` (emit non-empty C) under `timeout 60`. ~33ms when healthy. The gate exists because the test suite compiles small single files — it never exercises the compiler's own large **multi-import** surface. On 2026-06-12 a binary passed every test, then hung (infinite hash probe in `std/hashset.blz`, activated by parse-level import dedup) on multi-import self-compile; the ungated checkpoint overwrote the healthy binary, poisoning ALL local recovery artifacts at once. If the gate fails, the rebuild **exits 1 with `CHECKPOINT REFUSED` and nothing is overwritten** — the previous checkpoint binary and tag snapshot stay good.
2. **Saves the binary**: `build/blitzc` → `build/blitzc.checkpoint`
3. **Snapshots the verified C into git**: `build/output.c` (the exact C the verified binary was linked from) is written into the git object database as a synthetic, parentless commit — `git hash-object -w` → `git mktree` → `git commit-tree` — and `git tag -f blitz-checkpoint` moves the tag onto that commit. The commit message records which source commit it came from (`src @ <short-sha>`); read it with `git log -1 blitz-checkpoint`.

**Why a synthetic commit:** `build/` is git-ignored, so the old scheme (`git tag -f blitz-checkpoint HEAD`) tagged ordinary source commits that contained **no `output.c` blob at all** — recovery level 3 was fictional from day one (`git show blitz-checkpoint:build/output.c` always failed). The synthetic commit carries `build/output.c` in its own tree, so that exact command now works. Old snapshot commits become unreachable when the tag moves and are garbage-collected; branch history carries zero snapshot weight.

**The tag no longer points at a source commit.** Don't `git checkout blitz-checkpoint` expecting source — use the `src @ <sha>` in its commit message to find the matching source commit.

## Recovery: `./blitz.sh recover`

When the compiler breaks (self-compile fails with `E_TOPLEVEL_STATEMENT`, an `Expected …` syntax error, or similar — or **hangs**), run:

```bash
./blitz.sh recover
```

It tries 3 escalating levels (all gcc-based — the Python bootstrap was retired 2026-06-02). Every level's self-compile probe runs under `timeout 60`, because a poisoned binary can hang, not just fail (the 2026-06-12 failure mode) — recovery must escalate past a hang, not sit in it.

| Level | Method | Fixes |
|-------|--------|-------|
| 1 | **Relink** — recompile binary from `build/output.c` | Stale binary (output.c is newer) |
| 2 | **Checkpoint** — restore `blitzc.checkpoint` | Both binary and output.c are bad |
| 3 | **Git tag** — `git show blitz-checkpoint:build/output.c` from the snapshot commit, gcc it, probe it | output.c, binary AND checkpoint binary all bad (the 2026-06-12 incident class) |

Each level compiles, probes self-compilation under timeout, and if successful, runs a full `rebuild` to verify.

## Common Failure Scenarios

### Stale binary (Level 1 fix)
**Symptom**: `E_TOPLEVEL_STATEMENT` or an `Expected …` syntax error on valid code.
**Cause**: `build/output.c` was regenerated but the binary wasn't recompiled, or vice versa.
**Why it happens**: Manual intervention during a failed rebuild, or interrupted build.

### Parser/codegen bug in compiled binary (Level 2-3 fix)
**Symptom**: Self-compile fails (or hangs), but the source code looks correct.
**Cause**: A bug in `src/parser.blz` or `src/codegen.blz` was compiled into the binary. The binary itself has the bug, so it can't compile the fix.
**Why it happens**: Tests passed on user code but the bug only manifests on the compiler's own complex nesting patterns.

### Poisoned candidate caught at the gate (no recovery needed)
**Symptom**: `./blitz.sh rebuild` ends with `✗ CHECKPOINT REFUSED: the new binary failed (or hung) self-compiling src/main.blz`.
**Meaning**: tests passed but the new binary can't handle the multi-import self-compile — the 2026-06-12 class. Nothing was overwritten: the checkpoint binary and the `blitz-checkpoint` tag are untouched, and the rebuild has already rolled `build/blitzc` back to the pre-rebuild compiler (`↩ rolled back to the pre-rebuild compiler`).
**Action**: debug the source change that produced the poisoned generation — the message prints the command that reproduces the failing self-compile. Run `./blitz.sh recover` only if the rebuild printed `WARN: no rollback copy available` instead (level 2 restores the checkpoint binary).

### Tag carries no snapshot (legacy format)
**Symptom**: Level 3 prints `Tag carries no output.c snapshot (pre-2026-06-12 format...)`.
**Cause**: The `blitz-checkpoint` tag was last moved by the old scheme, which tagged a source commit instead of a snapshot commit.
**Fix**: Any successful `./blitz.sh rebuild` (here or on another machine with a working compiler) refreshes the tag to the snapshot format.

### All levels fail (manual work)
**Symptom**: All three automated levels fail.
**Cause**: No usable `build/output.c`, no checkpoint binary, and the git-tagged snapshot is missing or too old to compile current source.
**Workaround**: Check out a known-good commit, run `./blitz.sh rebuild` to regenerate `build/output.c` and the checkpoint, then return to your work. If another clone/machine has a pushed tag, `git fetch origin tag blitz-checkpoint` first and re-run level 3 via `./blitz.sh recover`. For the related self-compile chicken-and-egg when changing `performs` on `std/*.blz`, see the "Bootstrap Dance" in [`08_bootstrap_dance.md`](08_bootstrap_dance.md).

## Off-machine durability

`blz rebuild` never touches the network: its snapshot lives in this clone's `.git`. Three things now carry one off the machine, in order of how often:

- **CI publishes `blitz-checkpoint` on every push to master** — the fixpoint-verified `output.c` of master's own tree (reused from the pull request run when the tree matches; see [`09_github.md`](09_github.md)).
- **Every release** (`v*` tag) carries that `output.c` as an asset, `blitz-<ver>-output.c`, so a release alone rebuilds the compiler with gcc.
- **`checkpoint-health`** (weekly) proves the published seed still brings master to a byte-identical fixpoint, and opens a `checkpoint` issue when it does not.

What that leaves to you is **pinning**: the floating tag moves on every push, so before risky compiler surgery, mint a dated snapshot that nothing will move — and confirm the remote tag is the one you expect.

> **Use the `checkpoint-offsite` skill** (`.claude/skills/checkpoint-offsite/`) rather than pushing by hand. It verifies the snapshot before publishing it: that the tag carries an `output.c` blob at all, that the `src @ <sha>` generation is actually reachable from master (a rebuild run on an unmerged agent branch checkpoints THAT branch), and that master itself is pushed — then mints a dated tag beside the floating one, since `tag -f` onto a parentless commit leaves exactly one snapshot and gc's the previous. Dated `blitz-checkpoint-*` tags are immutable on the remote (a ruleset refuses a move or delete), so a name already taken gets a suffix, never a force.

The bare command, when you already know the snapshot is good:

```bash
git push -f origin blitz-checkpoint
```

A fresh clone can then recover via the same level-3 path after `git fetch origin tag blitz-checkpoint`.

## Prevention

1. **Always use `./blitz.sh rebuild`** — never manually compile steps separately
2. **Never overwrite `build/blitzc.checkpoint`** manually
3. **Don't delete the `blitz-checkpoint` git tag**
4. **Test self-compilation after parser/codegen changes** — `rebuild` does this automatically (and the gate re-proves it before checkpointing)

## Files

| File | Purpose |
|------|---------|
| `build/blitzc` | Active compiler binary |
| `build/blitzc.checkpoint` | Last known-good binary (auto-saved, gate-verified) |
| `blitz-checkpoint` (git tag) | Synthetic snapshot commit carrying the last gate-verified `build/output.c` (NOT a source commit; `src @ <sha>` in its message names the source generation) |
| `build/output.c` | Generated C code from last self-compile |
| `build/checkpoint_verify.c` | Scratch output of the checkpoint gate's self-compile probe (deleted after each run) |
