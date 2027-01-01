#!/usr/bin/env bash
# A contract predicate is evaluated exactly (R63 D5): in 128 bits, so a
# predicate over sums and single products of 64-bit values never fails on its
# own arithmetic — and one whose arithmetic exceeds even 128 bits (a product of
# three 64-bit values) stops the program at its site instead of deciding the
# contract on a wrong value. The in-range half is also covered in-process by
# test/test_contract_exact_eval.blz; the stop needs a process to observe.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

cat > "$TMP/cube.blz" <<'EOF'

fn cube_ok(a: i64) -> Result<i64>
    ensure a * a * a >= 0 - a
    return Ok(a)
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    const line: string = Stdin.readLine(&arena, 64) ?? "0"
    const m: i64 = line.trim(&arena).toInt() ?? 0
    println(cube_ok(m).ok)
end
EOF
"$BLITZC" "$TMP/cube.blz" "$TMP/cube.c" > "$TMP/fe4.log" 2>&1 || { cat "$TMP/fe4.log"; fail "front end rejected the cube program"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/cube.c" -o "$TMP/cube" -O0 -lm -w || fail "gcc rejected the cube program"
OUT=$(echo 3000000000 | "$TMP/cube" 2>&1); RC=$?
[ "$RC" -eq 0 ] && [ "$OUT" = "true" ] || fail "a predicate exact in 128 bits was not evaluated exactly (rc=$RC): $OUT"
ERR=$(echo 9223372036854775807 | "$TMP/cube" 2>&1 >/dev/null); RC=$?
[ "$RC" -ne 0 ] || fail "a predicate past 128 bits did not stop"
[ "$ERR" = "overflow: a * a * a at $TMP/cube.blz:3" ] || fail "a predicate past 128 bits named the wrong site: $ERR"

echo "PASS api_test_contract_wide.sh"
