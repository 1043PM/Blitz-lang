#!/usr/bin/env bash
# The grid of `*e` (tools/deref_grid.py): every position a dereference stands in,
# crossed with every kind of operand, each cell one program that must run, or be
# rejected with T044 and nothing else. The position is the axis fixes have missed
# (#1012: the operand of `*` was asked nowhere; then only where its type did not
# depend on a type parameter), so a new one is a row of the grid, asked of every
# kind.
#
# Non-vacuous: with T044 switched off (BLITZ_ABLATE) the same cells must fail.
set -euo pipefail
BLITZC="$1"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO"

python3 tools/deref_grid.py "$BLITZC"

if out="$(BLITZ_ABLATE=T044 python3 tools/deref_grid.py "$BLITZC" --only "const x: i64 = *e")"; then
    echo "FAIL: the grid passes a compiler that never reports T044"
    printf '%s\n' "$out"
    exit 1
fi
grep -q "gcc refuses the generated C" <<<"$out" || { echo "FAIL: with T044 off, the grid saw no cell reach gcc"; printf '%s\n' "$out"; exit 1; }
echo "ok: and it fails a compiler whose T044 is off"
