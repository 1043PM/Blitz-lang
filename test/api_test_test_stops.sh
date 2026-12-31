#!/usr/bin/env bash
# `test "…" stops "<text>"` (R69 D7): the test passes when its body
# STOPS with a report containing the text, and fails when the body completes,
# returns an Error, or stops with any other report. It composes with `cases`,
# where every row must stop.
#
# Needs the api_test shape: half of what is asserted is a test FAILING — the
# harness's verdict on a body that did the wrong thing — and a failing test
# block cannot be part of the suite that runs this. Each case is paired with its
# control, so a harness that passed or failed everything is caught.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$REPO" || fail "cannot cd to the repo"

cat > "$TMP/stops.blz" <<'EOF'
fn halve(n: i64) -> i64
    require n % 2 == 0
    require n >= 0
    return n / 2
end

struct Row
    n: i64
end

test "a violated require stops" stops "precondition: n >= 0"
    println(halve(0 - 4))
end

test "another report does not match" stops "postcondition"
    println(halve(0 - 4))
end

test "completing fails" stops "precondition"
    println(halve(4))
end

test "an Error fails" stops "precondition"
    assertEq(1, 2)?
end

test "an overflow is a stop too" stops "overflow: big + 1"
    const big: i64 = 9223372036854775807
    println(big + 1)
end

test "every row stops" stops "precondition: n % 2 == 0" cases [
    Row { n: 3 },
    Row { n: 5 },
]
    println(halve(case.n))
end

test "a row that completes fails the table" stops "precondition" cases [
    Row { n: 3 },
    Row { n: 4 },
]
    println(halve(case.n))
end

test "an ordinary test beside them"
    assertEq(halve(8), 4)?
end
EOF

"$BLITZC" "$TMP/stops.blz" "$TMP/stops.c" > "$TMP/fe.log" 2>&1 || { cat "$TMP/fe.log"; fail "front end rejected the stops tests"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/stops.c" -o "$TMP/stops" -O0 -lm -w || fail "gcc rejected the stops tests"
OUT=$("$TMP/stops" 2>&1); RC=$?
[ "$RC" -eq 1 ] || fail "a suite with failing tests exits 1 (got $RC)"

has() { grep -qxF -- "$1" <<< "$OUT" || fail "missing line: $1
--- output ---
$OUT"; }
has "test a violated require stops ... ok"
has "test another report does not match ... FAILED: stopped with \"precondition: n >= 0 (-4 >= 0) — halve(0 - 4) at $TMP/stops.blz:16\", which does not contain \"postcondition\""
has "FAILED: the body completed without stopping; expected a stop whose report contains \"precondition\""
has "test an Error fails ... FAILED: the body returned an Error instead of stopping: assertion failed: expected 2, got 1"
has "test an overflow is a stop too ... ok"
has "test every row stops"
has "test a row that completes fails the table"
has "test an ordinary test beside them ... ok"
has "test result: FAILED. 4 passed; 4 failed"
# The table: both rows of the first stop; the second row of the second completes.
[ "$(sed -n '/^test every row stops$/,/^test a row/p' <<< "$OUT" | grep -c "case\[[01]\] ... ok")" = 2 ] \
    || fail "every row of a stopping table passes
$OUT"
grep -q "case\[0\] ... ok" < <(sed -n '/^test a row that completes/,/^test an ordinary/p' <<< "$OUT") \
    || fail "the row that stops passes
$OUT"

echo "PASS api_test_test_stops.sh"
