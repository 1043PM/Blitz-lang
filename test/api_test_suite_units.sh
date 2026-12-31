#!/usr/bin/env bash
# `BLITZ_UNITS=1 blz test`: a native test that was built as one unit passes like any other, so the suite counts
# what its workers built, by either launcher. Two functions that the shell's workers were not handed made every
# test one unit, with the error in /dev/null, and the suite was green for a day.
#
# A small tree with this one's compiler: three tests, by the shell and by build/blz_run. Then what has to fail:
# the shell's workers without one of those functions, and a cache that cannot be had. And what has not to, and is
# said: a folder of headers from the environment, a C compiler that has no units. A test that binds a C header has them.
set -euo pipefail
BLITZC="$(cd -- "$(dirname -- "$1")" && pwd)/$(basename -- "$1")"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/unchecked.sh"
if [ "$(uname -s)" != "Linux" ]; then blz_not_here "api_test_suite_units.sh" "Linux, and this is $(uname -s)"; fi
command -v clang > /dev/null 2>&1 || { echo "FAIL: clang is not installed: a program of several units is compiled with it"; exit 1; }
"$REPO/tools/run/make.sh"
H="$(mktemp -d "${TMPDIR:-/tmp}/blitz_suite_units.XXXXXX")"
trap 'rm -rf "$H"' EXIT
fail() { echo "FAIL: $1"; echo "${2:-}" | tail -n 25; exit 1; }
for d in lib std tools bin src; do ln -s "$REPO/$d" "$H/$d"; done
cp "$REPO/blitz.sh" "$H/"
mkdir -p "$H/build" "$H/test"
ln -s "$BLITZC" "$H/build/blitzc"
ln -s "$REPO/build/blz_run" "$H/build/blz_run"
for t in a b c; do printf 'test "%s"\n    println("%s")\nend\n' $t $t > "$H/test/test_$t.blz"; done
printf '@extern(header: "<stdlib.h>", symbol: "llabs")\nfn far(n: i64) -> i64 performs unsafe\nend\ntest "bound"\n    assert(far(-3) == 3)?\nend\n' > "$H/test/test_bound.blz"
printf 'test_%s.blz\n' a b c > "$H/only"
# What the suite this runs in was asked for is not asked of these.
unset BLITZ_RUN BLITZ_UNITS BLITZ_UNITS_LOG BLITZ_CC BLZ_EDIT_CC
export BLITZ_HOME="$H" BLITZ_TEST_ONLY="$H/only" BLITZ_TEST_JOBS=1
suite() { RC=0; OUT="$(cd "$H" && env "$@" bash blitz.sh test 2>&1)" || RC=$?; LAST="$(tail -n 1 <<< "$OUT")"; }

for r in shell driver; do
    U=(BLITZ_RUN=$r BLITZ_UNITS=1 BLITZ_UNIT_CACHE="$H/cache")
    suite "${U[@]}" BLITZ_UNITS_LOG="$H/log.$r"
    [ "$RC" -eq 0 ] && grep -q "built from units: 3; as one unit: 0\." <<< "$LAST" || fail "$r: three tests from units, status $RC" "$OUT"
    n="$(grep -cE '^[0-9]+ units, compiled: ' "$H/log.$r" || true)"
    [ "$n" -eq 3 ] || fail "$r: the caller's log has $n builds of 3" "$(cat "$H/log.$r")"

    suite BLITZ_RUN=$r
    [ "$RC" -eq 0 ] && ! grep -q "built from units" <<< "$LAST" || fail "$r: a suite asked for no units speaks of them, status $RC" "$OUT"

    : > "$H/file"
    suite "${U[@]}" BLITZ_UNIT_CACHE="$H/file/cache"
    [ "$RC" -eq 1 ] && grep -q "3 native test(s) of 3 were built as one unit" <<< "$OUT" && grep -q "test_b.blz: one unit: " <<< "$OUT" \
        || fail "$r: a cache that cannot be had, status $RC, want 1 and each test with its reason" "$OUT"

    printf 'test_%s.blz\n' a b c bound > "$H/only"
    suite "${U[@]}"
    [ "$RC" -eq 0 ] && grep -q "built from units: 4; as one unit: 0\." <<< "$LAST" || fail "$r: a test with a C header, status $RC" "$OUT"
    printf 'test_%s.blz\n' a b c > "$H/only"
    mkdir -p "$H/inc"
    suite "${U[@]}" C_INCLUDE_PATH="$H/inc"
    [ "$RC" -eq 0 ] && grep -q "built from units: 0; as one unit: 3 (no units here: C_INCLUDE_PATH is set)" <<< "$LAST" || fail "$r: a folder of headers from the environment, status $RC" "$OUT"

    if command -v gcc > /dev/null 2>&1; then
        suite "${U[@]}" BLITZ_CC=gcc
        [ "$RC" -eq 0 ] && grep -q "built from units: 0; as one unit: 3 (no units here: .*gcc is not clang)" <<< "$LAST" || fail "$r: a C compiler that has no units is no fault, status $RC" "$OUT"
    fi
done

# The fault itself: a worker that misses one function says nothing, and that is counted.
grep -qF 'export -f $(compgen -A function blz_units_)' "$H/blitz.sh" || fail "blitz.sh no longer hands its workers the functions of a build from units by their prefix"
sed -i 's/export -f $(compgen -A function blz_units_)/&; export -n -f blz_units_start/' "$H/blitz.sh"
suite BLITZ_RUN=shell BLITZ_UNITS=1 BLITZ_UNIT_CACHE="$H/cache"
[ "$RC" -eq 1 ] && grep -q "test_b.blz: its build said nothing" <<< "$OUT" || fail "workers without blz_units_start, status $RC, want 1" "$OUT"
# A cache that is trimmed keeps the folders a build beside it has just made, empty as they are: taken from under
# it, its units did not compile, it threw the runtime away, and the next build was one unit too.
C="$H/room"; mkdir -p "$C/at-1/.7.7/hit" "$C/at-1/.7.7/new" "$C/rt-1/u" "$C/rt-0/u"
touch -d "2 hours ago" "$C/rt-0/u"
( . "$REPO/tools/units.sh"; U_ROOT="$C"; BLITZ_UNIT_CACHE_MB=1; blz_units_room 1; blz_units_room 1 ) || true
[ -d "$C/at-1/.7.7/hit" ] && [ -d "$C/at-1/.7.7/new" ] && [ -d "$C/rt-1/u" ] || fail "a trim of the cache took folders just made" "$(cd "$C" && find .)"
[ ! -d "$C/rt-0/u" ] || fail "a trim of the cache leaves an empty folder nobody touched for hours"
echo "a suite asked for units builds each native test from them, by both launchers, or fails and says why"
