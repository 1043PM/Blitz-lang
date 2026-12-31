---
name: checkpoint-offsite
description: Pin and confirm the Blitz recovery snapshot (build/output.c on the blitz-checkpoint tag) off this machine — verify it is fresh, self-consistent and built from a commit on master, mint an immutable dated tag, and check what the remote holds. CI already republishes the floating tag on every push to master; this is for pinning before risky compiler surgery, before wiping/reinstalling a machine, after a CI failure on master, or on request — "save output.c", "protect the compiler", "back up the checkpoint", "is my recovery chain safe?".
---

# Get the recovery snapshot off this machine

Blitz is self-hosted and the Python bootstrap is retired. `src/*.blz` on GitHub is
**not** a recoverable compiler on its own — recovery needs `build/output.c` (gcc turns
it into a working binary, which then rebuilds everything). That file is git-ignored and
lives only in this clone's `.git`, carried by the `blitz-checkpoint` tag.

`blitz.sh` never pushes anything, but **CI does**: every push to master republishes
`blitz-checkpoint` from master's own verified tree, every `v*` release carries the
`output.c` as an asset, and a weekly workflow checks that the published seed still
reaches a fixpoint ([`09_github.md`](../../../docs/ai/skills/09_github.md)). The routine
case is covered without this skill. What it is still for:

- **Pinning** a dated snapshot before risky compiler surgery — the floating tag moves on
  every push to master, and a dated one never does.
- **Confirming** the remote tag is the snapshot you believe it is, e.g. after a CI
  failure on master or before wiping a machine.

Mechanism reference: [`docs/ai/skills/06_checkpoint_recovery.md`](../../../docs/ai/skills/06_checkpoint_recovery.md).

## Run the four checks first — do not push a bad snapshot

A pushed-but-broken snapshot is worse than none: it reads as protection and isn't.
Each check below has a failure action. Do not skip to the push.

### 1. The tag exists and actually carries the blob

```bash
git cat-file -e blitz-checkpoint:build/output.c && echo "OK: snapshot blob present"
```

Fails → the tag is missing or in the pre-2026-06-12 legacy format (it tagged a source
commit, which carries no `output.c`). **Action:** run `blz rebuild`; a successful
rebuild rewrites the tag in the snapshot format.

### 2. The snapshot's source generation is ON master

This is the check that catches the real drift. The checkpoint records its source commit
as `src @ <sha>` in its message, and `blz rebuild` checkpoints whatever is checked out —
including an unmerged agent branch or worktree.

```bash
git log -1 --format=%s blitz-checkpoint
```

Take the `<sha>` from `src @ <sha>` and confirm it is reachable from master:

```bash
git merge-base --is-ancestor <sha> master && echo "OK: on master" || echo "DRIFT: not on master"
```

`DRIFT` → the snapshot rebuilds a compiler that does not match your published source.
**Action:** `git checkout master` then `blz rebuild`, and re-run these checks. Push a
drifted snapshot only as a deliberate stopgap, and say so in the report.

### 3. The snapshot is not stale relative to master

```bash
git diff --stat <sha>..master -- src/ std/ lib/ | tail -1
```

Empty output is ideal. A large diff means recovery level 3 may print
`Git checkpoint snapshot too old for current source` and fail. **Action:** `blz rebuild`
on master to refresh it.

### 4. Source itself is pushed

The snapshot is useless without the source it rebuilds.

```bash
git status -sb | head -1
```

Any `[ahead N]` → push master first.

## Mint a dated, immutable snapshot

`blitz.sh` force-moves `blitz-checkpoint` onto a **parentless** commit, so the previous
snapshot becomes unreachable and is garbage-collected. There is exactly one, and a
poisoned checkpoint destroys the last good one. Pin the current verified snapshot under
a name nothing will move before pushing:

```bash
git tag "blitz-checkpoint-$(date +%F)" blitz-checkpoint
```

If the name already exists — locally or on the remote (`git ls-remote --tags origin
"blitz-checkpoint-$(date +%F)*"`) — append `-2`, `-3`, … rather than forcing. The remote
enforces it: a ruleset refuses any move or delete of a `blitz-checkpoint-*` tag.

## Push

The dated tag always. The floating one **only when yours is newer than the remote's** —
CI already republishes it on every push to master, and forcing an older local snapshot
over it moves the bootstrap seed backwards. Compare the two source generations:

```bash
git fetch -q origin "+refs/tags/blitz-checkpoint:refs/remote-checkpoint" && git log -1 --format=%s refs/remote-checkpoint
```

Push the floating tag only if your `src @ <sha>` is a strict descendant of the remote's.
It needs `--force` (it moves every rebuild); the dated one never does.

```bash
git push origin --force blitz-checkpoint
```

```bash
git push origin "blitz-checkpoint-$(date +%F)"
```

Pushing is outward-facing: confirm with the user before running these unless they
already asked for the push in this session. If git cannot authenticate
non-interactively (`could not read Username for 'https://github.com'`), hand the
commands to the user to run in their own terminal rather than configuring credentials.

## Verify it landed — the step that makes this real

```bash
git ls-remote --tags origin "blitz-checkpoint*"
```

The floating tag and today's dated tag must both appear. **A push you did not verify is
not a backup.** If `ls-remote` cannot authenticate, ask the user to confirm the tags are
visible on GitHub.

## Report back

State plainly: which tags are now on the remote, the snapshot's source commit and
whether it is on master, and any check that failed and was pushed anyway. If a check
failed and was not resolved, say the recovery chain is still incomplete — do not report
success because the push command exited 0.

## Recovery from a fresh clone (what this protects)

Worth quoting when the user asks what the backup buys them:

```bash
git fetch origin tag blitz-checkpoint && blz recover
```

Level 3 reads `git show blitz-checkpoint:build/output.c`, gcc's it, probes
self-compilation, and rebuilds. That path only exists if the tag was pushed.

## Out of scope

- **The checkpoint binary** (`build/blitzc.checkpoint`, ~900 KB) stays local by
  design. It is a speed shortcut; `output.c` + gcc is the complete recovery, and the
  binary is not portable across machines anyway.
- **Automating the push inside `blz rebuild`** — a network call in the rebuild hot path
  is a separate decision for the owner, not something this skill should introduce.
- **Tracking `output.c` as a versioned file** (e.g. `recovery/output.c` on master, ~262 KB
  gzipped) is a more robust alternative that rides every ordinary push. It is a repo-layout
  change; propose it, do not make it unilaterally.
