#!/usr/bin/env bash
# The HARD cap still kills the process.
#
# growth_cap is a BUDGET: crossing it marks the arena and allocation continues,
# so a budget can never be worse than no budget. hard_cap is the other thing —
# the ceiling past which the program is presumed to be leaking — and it keeps
# the abort that used to fire at the budget. Without this test the change would
# read as "Blitz stopped being able to bound memory at all".
#
# Needs the api_test shape rather than a `test` block: the failure IS a process
# exit, which a harness running in-process cannot observe.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="$REPO/build/blitzc"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

cat > "$TMP/hard.blz" <<'EOF'

fn burn(arena: *Arena, rounds: i64) -> i64
    mut total: i64 = 0
    for i in 0 .. rounds
        const s: string = String.fromInt(arena, i)
        const j: string = s.concat(arena, "-padding-to-force-a-grow")
        total = total + j.length
    end
    return total
end

fn main()
    mut arena = Arena.new(1024)
    defer arena.destroy()
    arena.setGrowthCap(4096)
    arena.setOomPolicy(1)
    arena.setHardCap(65536)
    println(burn(&arena, 100000))
    println(arena.overflowed())
end
EOF

"$BLITZC" "$TMP/hard.blz" "$TMP/hard.c" >/dev/null 2>&1 || fail "front end rejected the hard-cap program"
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/hard.c" -o "$TMP/hard" -O0 -lm -w 2>/dev/null || fail "gcc rejected the hard-cap program"

OUT=$("$TMP/hard" 2>&1); RC=$?
# EVIDENCE(errors-hard-cap): the hard cap ends the process
[ "$RC" -ne 0 ] || fail "hard cap did not abort (exit 0)"
grep -q "Arena hard cap exceeded" <<< "$OUT" || fail "aborted without naming the hard cap (got: $OUT)"

# …and the SAME program without a hard cap must run to completion, which is what
# proves the abort came from the hard cap rather than from the budget.
sed 's/    arena.setHardCap(65536)//' "$TMP/hard.blz" > "$TMP/soft.blz"
"$BLITZC" "$TMP/soft.blz" "$TMP/soft.c" >/dev/null 2>&1 || fail "front end rejected the soft-only program"
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/soft.c" -o "$TMP/soft" -O0 -lm -w 2>/dev/null || fail "gcc rejected the soft-only program"
"$TMP/soft" >/dev/null 2>&1 || fail "budget-only program aborted — a budget must never be worse than no budget"

# Inside a `test` block the hard cap FAILS that test, and the reason is on the
# test's own FAILED line — not on stderr beside an "exited with status 1".
cat > "$TMP/in_test.blz" <<'EOF'
test "hard cap"
    mut a = Arena.new(1024)
    defer a.destroy()
    a.setHardCap(4096)
    mut s: string = "x"
    for i in 0 .. 10000
        s = s.concat(&a, "yy")
    end
    assertTrue(s.length > 0)?
end

test "after it"
    assertEq(1, 1)?
end
EOF
"$BLITZC" "$TMP/in_test.blz" "$TMP/in_test.c" >/dev/null 2>&1 || fail "front end rejected the in-test hard-cap program"
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/in_test.c" -o "$TMP/in_test" -O0 -lm -w 2>/dev/null || fail "gcc rejected the in-test hard-cap program"
OUT=$("$TMP/in_test" 2>"$TMP/in_test.err"); RC=$?
[ "$RC" -eq 1 ] || fail "a suite whose test hit the hard cap exits 1 (got $RC)"
grep -qE '^test hard cap \.\.\. FAILED: Arena hard cap exceeded! Requested: [0-9]+, In use: [0-9]+, Hard Cap: 4096$' <<< "$OUT" \
    || fail "the FAILED line does not carry the hard cap's reason
--- stdout ---
$OUT
--- stderr ---
$(cat "$TMP/in_test.err")"
grep -qxF "test after it ... ok" <<< "$OUT" || fail "the suite did not continue past the stopped test
$OUT"

echo "PASS api_test_arena_hard_cap.sh"
