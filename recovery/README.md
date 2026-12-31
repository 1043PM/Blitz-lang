# Recovery snapshot (off-machine copy)

<!-- UNVERIFIED -->

> This page has not been checked against the code yet.

`output.c` here is the same artifact the `blitz-checkpoint` tag carries, committed as an
ordinary tracked file so it rides an ordinary push.

**Why a second copy exists.** The tag is the only bootstrap seed — Blitz is self-hosted
and the Python bootstrap is retired, so `src/*.blz` on GitHub is not a buildable compiler
on its own. On 2026-08-10 the published tag had drifted 48 commits behind master, across
the 0.6.2 → 0.7.0 language line, and could no longer compile what it was meant to seed.
CI seeds *from that tag* and refreshes it only after a green `blz check`, so the failure
was self-sustaining: ten consecutive master runs died in the bootstrap step, `blz check`
and the tag refresh were skipped every time, and the seed aged one commit further with
each push.

## What this snapshot is

| | |
|---|---|
| Source commit | `8ea2976` (on master) |
| Compiler version | `blitz 0.7.0` |
| sha256 (first 16) | `ad1a685f8e1bdd1e` |

Verified by function, not by metadata: a clean tree at `8ea2976` plus this file, compiled
with the exact command CI uses, produces a `0.7.0` binary that self-compiles master with
0 errors and 53,918 lines of emitted C.

## Recovering from it

```bash
git clone <repo> && cd blitz
mkdir -p build && cp recovery/output.c build/output.c
gcc -fwrapv -ffp-contract=off -I lib build/output.c -o build/blitzc_native -O2 -lm -w
build/blitzc_native --version        # blitz 0.7.0
./blitz.sh check                     # rebuilds, converges the fixpoint, re-tags
```

The last step regenerates `blitz-checkpoint` locally; push it to restore the tag-based
path (`blz recover` level 3, and CI's seed).

**That push is not always available, which is the second reason this file exists.** An
environment whose git credentials cover branches but not `refs/tags/*` — a sandboxed
agent container, a CI token scoped to `contents:write` on branches only — gets
`HTTP 403` on the tag and nothing else. Measured rather than assumed: a *lightweight tag
carrying zero new objects* fails identically, so the refusal is on the ref namespace, not
on the 2 MB blob. From such a machine the tag simply cannot be refreshed, and this
tracked file is the only snapshot that reaches the remote.

## The constraint that broke CI once — read this before adding a language feature

The seed must be able to parse the `std/` it ships with. A commit that teaches the
compiler something AND uses it in `std/` cannot be built by any earlier seed: CI
bootstraps from the published snapshot on every run, so the snapshot has to be
refreshed in the SAME push. That is what happened on 5fdd7c9 — `@doc` learned to
attach to generic declarations, `std/` immediately used it, and the seed from the
previous commit could not parse `std/vec.blz` any more. The bootstrap step passed
and `blz check` died on the first line.

## Keeping it honest

A snapshot is only a seed while it can still compile the source it ships with. Refresh
this file whenever the tag is refreshed — otherwise it becomes the same stale artifact it
was added to replace, with the added cost of looking like protection. The durable fix is
to write it on every `blz rebuild` rather than by hand; that is a repo-layout decision,
proposed and deliberately not taken unilaterally.
