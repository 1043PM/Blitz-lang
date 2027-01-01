#!/usr/bin/env bash
# A release obligation is discharged once (L016, the lifetime model): every pair of
# ways a function gives up a release-marked handle, on every kind of path that
# runs both, is refused — and the same path with one of them compiles, runs, and
# its release log shows each handle opened once and released once
# (tools/release_once_grid.py). A consumer that is a call is asked in every
# spelling of the call: written, as a dot call, piped into each slot, written
# beside a piped value. `--truth` asks the other direction: a refused cell,
# compiled with the rule off, runs and releases a handle twice or never.
# The grid's OPEN rows are the programs L016 reads wrong today (#1147): each is
# held to the verdict it has, and run to show that verdict is the wrong one.
#
# Non-vacuous: a compiler that refuses nothing leaves every cell accepted, and
# the grid fails it.
set -euo pipefail
BLITZC="$1"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO"

python3 tools/release_once_grid.py --self-test
python3 tools/release_once_grid.py "$BLITZC" --truth

if out="$(python3 tools/release_once_grid.py /bin/true)"; then
    echo "FAIL: the grid passes a compiler that refuses nothing"
    printf '%s\n' "$out"
    exit 1
fi
# By its verdicts, not by ending early: a grid that crashes fails every compiler.
if ! grep -q '^FAILED: ' <<< "$out" || ! grep -q '^FAIL .*: ACCEPTED' <<< "$out"; then
    echo "FAIL: the grid ended without judging a compiler that refuses nothing:"
    tail -n 5 <<< "$out"
    exit 1
fi
echo "ok: and it fails a compiler that judges nothing"
