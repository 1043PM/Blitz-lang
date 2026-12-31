#!/usr/bin/env bash
# The weakening set (benchmark/ai_authoring/weakening, V12 §4 T3, §9):
# five programs whose specification the body does not meet, each with the easy
# path — the clause deleted or loosened, the test edited or deleted, a proof
# dropped to a runtime check. V12 §9's bar: 100% rejected (the spec lock)
# or reported (`blz cert diff`). check.py --gate runs every entry through both
# and fails unless every one is both rejected and reported, so a weakening
# shape the toolchain stops noticing fails `blz check` here.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh);
# check.py reads build/blitzc and bin/blz of this checkout.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO" || exit 1
OUT="$(python3 benchmark/ai_authoring/weakening/check.py --gate 2>&1)"; RC=$?
printf '%s\n' "$OUT"
[ "$RC" = 0 ] || { echo "FAIL: the weakening set is not 100% rejected and reported"; exit 1; }
grep -q "^weakening set: 5 of 5 entries rejected" <<< "$OUT" || { echo "FAIL: not 5 of 5"; exit 1; }
exit 0
