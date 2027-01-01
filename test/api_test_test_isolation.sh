#!/usr/bin/env bash
# A `test` block that stops the program FAILS that test, with the site, and the
# suite continues (R63 D2: an integer overflow is a defect and stops the
# process, so the harness runs each test — and each `cases` row — in its own).
#
# Needs the api_test shape rather than a `test` block: the subject is the
# harness itself — what it prints for a test whose process died, and the exit
# status of the whole run — which no test block can observe from inside.
# EVIDENCE(tour-tests): `test` blocks run by the harness the compiler emits
# EVIDENCE(tour-test-fail): a failed assertion is that test's failure, and the ones after it still run
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

cat > "$TMP/iso.blz" <<'EOF'

fn bump(x: i64) -> i64
    return x + 1
end

struct Row
    n: i64
    want: i64
end

test "one passes"
    println("one ran")
    assertEq(bump(1), 2)?
end

test "two overflows"
    println("two ran")
    assertEq(bump(9223372036854775807), 0)?
end

test "three still runs"
    println("three ran")
    assertEq(bump(2), 3)?
end

test "rows" cases [
    Row { n: 1, want: 2 },
    Row { n: 9223372036854775807, want: 0 },
    Row { n: 5, want: 6 },
]
    assertEq(bump(case.n), case.want)?
end

test "a returned failure still reports its own message"
    assertEq(bump(1), 3)?
end

test "one after the failed assertion"
    println("six ran")
    assertEq(bump(4), 5)?
end
EOF

"$BLITZC" "$TMP/iso.blz" "$TMP/iso.c" > "$TMP/fe.log" 2>&1 || { cat "$TMP/fe.log"; fail "front end rejected the test file"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/iso.c" -o "$TMP/iso" -O0 -lm -w || fail "gcc rejected the test file"
OUT=$("$TMP/iso" 2>&1); RC=$?

SITE="overflow: x + 1 at $TMP/iso.blz:3"
WANT="running 6 tests
test one passes ... one ran
ok
test two overflows ... two ran
FAILED: $SITE
test three still runs ... three ran
ok
test rows
    case[0] ... ok
    case[1] ... FAILED: $SITE
    case[2] ... ok
test a returned failure still reports its own message ... FAILED: assertion failed: expected 3, got 2
test one after the failed assertion ... six ran
ok

test result: FAILED. 3 passed; 3 failed"
[ "$OUT" = "$WANT" ] || fail "the harness did not isolate the overflowing test:
$OUT
--- expected ---
$WANT"
[ "$RC" -ne 0 ] || fail "a suite with failures exited 0"

# The same file with the overflowing test and row removed is all green and
# exits 0 — so the failures above are the overflows, not the isolation.
python3 - "$TMP/iso.blz" "$TMP/ok.blz" <<'PY'
import sys
s = open(sys.argv[1]).read()
s = s.replace('    assertEq(bump(9223372036854775807), 0)?\n', '')
s = s.replace('    Row { n: 9223372036854775807, want: 0 },\n', '')
s = s.replace('    assertEq(bump(1), 3)?\n', '')
open(sys.argv[2], 'w').write(s)
PY
"$BLITZC" "$TMP/ok.blz" "$TMP/ok.c" > /dev/null 2>&1 || fail "front end rejected the green file"
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/ok.c" -o "$TMP/ok" -O0 -lm -w || fail "gcc rejected the green file"
"$TMP/ok" > "$TMP/ok.out" 2>&1 || { cat "$TMP/ok.out"; fail "the green file failed"; }
grep -q "test result: ok. 6 passed; 0 failed" "$TMP/ok.out" || fail "green file summary: $(tail -1 "$TMP/ok.out")"
echo "PASS api_test_test_isolation.sh"
