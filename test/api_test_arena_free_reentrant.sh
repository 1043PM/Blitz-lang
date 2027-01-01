#!/usr/bin/env bash
# The runtime's rule for a free inside a free (#662; lib/preamble.h, "A free
# inside a free") in the cases that need a cleanup to free an arena:
# test/free_reentrant/checker_off.blz. A cleanup frees no arena and starts no
# task (L019, #924), so the checker rejects every one of them; the runtime
# still absorbs them, for a program the checker does not see. The rest of the
# rule is test/test_arena_free_reentrant.blz, which compiles under the full
# checker. So this test checks, in order:
#   1. that the full checker rejects each of the file's four freeing cleanups
#      with L019, so a change in the verdict is seen here;
#   2. that with L015 and L019 ablated (BLITZ_ABLATE, as
#      test/api_test_stale_read.sh does), every block passes against lib/;
#   3. that against a copy of lib/ with the rule taken out (no check for a free
#      already running, and the cleanups walked without taking entries off, as
#      the runtime did before #662), the file fails.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
# EVIDENCE(memint-reentrant): a free inside a free returns
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
. "$REPO/tools/cflags.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_free_reentrant.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
SRC="$REPO/test/free_reentrant/checker_off.blz"
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -8 <<< "$2"; FAILS=$((FAILS + 1)); }

# 1. The full checker's verdict.
if BLITZ_HOME="$REPO" "$BLITZC" run "$SRC" "$TMP/full.c" > "$TMP/full.log" 2>&1; then
    fail "the full checker accepted checker_off.blz; if that is now right, move its blocks into test/test_arena_free_reentrant.blz"
else
    for c in SelfReset_destroy ResetOther_destroy SelfClosing_close SelfDestroy_destroy; do
        grep -q "^L019: '$c' is " "$TMP/full.log" \
            || fail "the cleanup $c is not rejected by L019" "$(cat "$TMP/full.log")"
    done
fi

# build_run <label> <libdir>: compile with L015 and L019 ablated against <libdir>, run;
# leaves the run's output in $TMP/<label>.out and its status in RC.
build_run() {
    RC=99
    if ! BLITZ_HOME="$REPO" BLITZ_ABLATE=L015,L018,L019,L021 "$BLITZC" run "$SRC" "$TMP/$1.c" > "$TMP/$1.fe" 2>&1; then
        fail "$1: the front end rejected it with L015 and L019 ablated" "$(cat "$TMP/$1.fe")"; return 1
    fi
    if ! gcc $BLZ_CSEM -w -O0 -I "$2" "$TMP/$1.c" -o "$TMP/$1.bin" -lm -lpthread 2> "$TMP/$1.cc"; then
        fail "$1: gcc rejected it" "$(tail -5 "$TMP/$1.cc")"; return 1
    fi
    RC=0
    "$TMP/$1.bin" > "$TMP/$1.out" 2>&1 || RC=$?
}

# 2. The rule holds.
if build_run rule "$REPO/lib"; then
    { [ "$RC" -eq 0 ] && grep -q '^test result: ok. 5 passed; 0 failed' "$TMP/rule.out"; } \
        || fail "checker_off.blz does not pass against lib/ (exit $RC)" "$(cat "$TMP/rule.out")"
fi

# 3. Without the rule, the file fails.
mkdir -p "$TMP/lib"
cp "$REPO"/lib/*.h "$TMP/lib/"
if ! python3 -I - "$REPO/lib/preamble.h" "$TMP/lib/preamble.h" <<'PY'
import sys
s = open(sys.argv[1]).read()
guard = "    if (__blitz_freeing != NULL && __blitz_arena_freeing(a)) return;"
pop = """    while (a->resource_count > 0) {
        const int64_t i = --a->resource_count;
        a->close_fns[i](a->resource_ptrs[i]);
    }"""
walk = """    for (int64_t i = a->resource_count - 1; i >= 0; i--) a->close_fns[i](a->resource_ptrs[i]);
    a->resource_count = 0;"""
lines = s.split("\n")
if sum(1 for l in lines if l.startswith(guard)) != 2 or s.count(pop) != 1:
    sys.exit("lib/preamble.h no longer has the two checks and the one walk this mutant takes out")
s = "\n".join(l for l in lines if not l.startswith(guard)).replace(pop, walk)
open(sys.argv[2], "w").write(s)
PY
then
    fail "could not build the mutant runtime; update this test with lib/preamble.h"
elif build_run mutant "$TMP/lib"; then
    { [ "$RC" -ne 0 ] && ! grep -q '^test result: ok' "$TMP/mutant.out"; } \
        || fail "checker_off.blz does not fail without the rule (exit $RC)" "$(cat "$TMP/mutant.out")"
fi

if [ "$FAILS" -ne 0 ]; then
    echo "FAIL: $FAILS case(s) of the free inside a free"
    exit 1
fi
echo "OK: the checker rejects checker_off.blz (L019); with L015 and L019 ablated it passes against lib/ and fails without the rule"
