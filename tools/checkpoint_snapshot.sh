#!/usr/bin/env bash
#
# Record a fixpoint-verified output.c as the `blitz-checkpoint` tag.
#
# build/ is git-ignored, so tagging a source commit would store no output.c
# (that made `recover` level 3 fictional until 2026-06-12). The snapshot is a
# synthetic parentless commit whose tree holds exactly one file,
# build/output.c, so `git show blitz-checkpoint:build/output.c` is both CI's
# bootstrap seed and the last resort of `blz recover`. Old snapshot commits
# become unreachable when the tag moves and are gc'd.
#
# ONE definition of that layout, for its two writers: `blz rebuild`, after its
# fixpoint gate, and CI, when a push to master carries a tree that already
# passed `blz check` on its pull request and the verified output.c is reused
# instead of re-derived.
#
# Usage:  tools/checkpoint_snapshot.sh <output.c> <src-label>
# Run from inside the repository. Prints the snapshot commit; on any failure it
# exits non-zero and the tag is not moved.
set -euo pipefail

if [ $# -ne 2 ]; then
    echo "usage: tools/checkpoint_snapshot.sh <output.c> <src-label>" >&2
    exit 2
fi
out_c="$1" src="$2"
if [ ! -s "$out_c" ]; then
    echo "checkpoint_snapshot: '$out_c' is missing or empty" >&2
    exit 1
fi

blob=$(git hash-object -w "$out_c")
sub=$(printf '100644 blob %s\toutput.c\n' "$blob" | git mktree)
tree=$(printf '040000 tree %s\tbuild\n' "$sub" | git mktree)
commit=$(git commit-tree "$tree" -m "blitz-checkpoint: verified output.c snapshot (src @ $src)")
git tag -f blitz-checkpoint "$commit" >/dev/null
echo "$commit"
