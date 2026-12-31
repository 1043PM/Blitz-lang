#!/usr/bin/env bash
#
# `blz test <file>` runs THE FILE IT WAS GIVEN, whatever else runs beside it.
#
# Two files with the same basename in two directories — the API suite has four
# tests that each write a `run.blz` into a temporary directory of their own and
# run `blitz.sh test run.blz` — are tested at the same time, several times
# over. Each run must report its own file's tests. The single-file path used to
# emit to build/test_c/<basename>.single.c, shared by both, so one run linked
# the C the other had just written and reported THAT program's result as its
# own (#962): measured 15 of 30 runs wrong on 15 concurrent pairs, a wrong PASS
# whenever the two files' outcomes matched. Each run now emits and links from
# files of its own and puts them at the shared names by a rename
# (blz_install_shared): the earlier `ln -f || cp -f` install wrote one run's
# binary into the other's when the two raced on the name. That second race is
# rarer — about one test run in twenty failed, four copies at once in the
# runner image — so this test catches it only some of the time; the shared C
# it catches at the first pair.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
fail() { echo "FAIL: $*"; exit 1; }

mkdir -p "$TMP/a" "$TMP/b"
printf 'test "only a"\n    assertEq(1, 1)?\nend\n' > "$TMP/a/run.blz"
printf 'test "b one"\n    assertEq(1, 1)?\nend\ntest "b two"\n    assertEq(2, 2)?\nend\n' > "$TMP/b/run.blz"

PAIRS=8
for i in $(seq 1 "$PAIRS"); do
    (cd "$TMP/a" && "$REPO/blitz.sh" test run.blz > "out.$i" 2>&1) &
    (cd "$TMP/b" && "$REPO/blitz.sh" test run.blz > "out.$i" 2>&1) &
    wait
done

for i in $(seq 1 "$PAIRS"); do
    grep -qxF "test result: ok. 1 passed; 0 failed" "$TMP/a/out.$i" \
        || fail "a/run.blz, pair $i, did not report its own one test:
$(cat "$TMP/a/out.$i")"
    grep -qxF "test result: ok. 2 passed; 0 failed" "$TMP/b/out.$i" \
        || fail "b/run.blz, pair $i, did not report its own two tests:
$(cat "$TMP/b/out.$i")"
done
echo "PASS: $PAIRS concurrent pairs of same-named test files each ran their own program"
