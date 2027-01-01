#!/usr/bin/env bash
# A program built from units reuses no object it should not (tools/units.sh,
# BLITZ_UNITS=1).
#
# tools/units_attack.py --quick: one cache lives through a build per thing an
# object depends on — the program, a C header and the one it reads, a header
# that hides another, the runtime as a unit and as its owner reads it, the
# flags, the C compiler, a file edited while it is compiled — and per check the
# cache makes of what it holds. After each, the program must print what the
# change makes it print, and the units compiled must be the ones it reached.
#
# The quick form fails on each weakness its `--mutants` plants in the driver.
# That proof, the damage of every file of the cache, builds side by side, random
# edits and the whole suite built from units run nightly
# (.github/workflows/nightly-units.yml).
set -euo pipefail
BLITZC="$(cd -- "$(dirname -- "$1")" && pwd)/$(basename -- "$1")"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/unchecked.sh"
if [ "$(uname -s)" != "Linux" ]; then blz_not_here "api_test_units.sh" "Linux, and this is $(uname -s)"; fi
command -v clang > /dev/null 2>&1 || { echo "FAIL: clang is not installed: a program of several units is compiled with it"; exit 1; }
BLITZC="$BLITZC" python3 "$REPO/tools/units_attack.py" --quick
