#!/usr/bin/env bash
# An element access `v[i]` on a Vec and `s[i]` on a string yields the element
# or stops the program at that line (R64 D1), in every build: the stop
# prints `bounds: <expr> (index I, length N) at <file>:<line>` on stderr and
# exits non-zero. A `test` that goes out of range FAILS that test with the same
# site, and the suite continues.
#
# Needs the api_test shape rather than a `test` block: the subject is a process
# that stops — its exit status and its stderr — and the same program built at
# -O0 and -O2 must stop at the same site. The index is read from stdin so gcc
# cannot fold the check away.
#
# Every case has an in-range neighbour that must print its element: a check
# that fired on every index would pass the first half.
# EVIDENCE(readme-index-stops): v[i] and s[i] out of range stop at that line, at -O0 and -O2
# EVIDENCE(card-exact): v[i] and s[i] outside 0 .. length stop at their line
# EVIDENCE(perf-checks): v[i] out of range stops in an optimized build as at -O0
# EVIDENCE(contrib-stops): an index out of range stops at its line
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

SRC="$TMP/bounds.blz"
cat > "$SRC" <<'EOF'
fn arg(arena: *Arena) -> i64
    const line: string = Stdin.readLine(arena, 64) ?? "0"
    return line.trim(arena).toInt() ?? 0
end

fn through(v: *Vec<i64>, i: i64) -> i64
    return v[i]
end

fn apply(x: i64, body: fn(i64) -> i64) -> i64
    return body(x)
end

generic fn elem<T>(v: *Vec<T>, i: i64) -> T
    return v[i]
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    const op: i64 = arg(&arena)
    const i: i64 = arg(&arena)
    mut v: Vec<i64> = Vec.filled(&arena, 3, 7)
    v[1] = 8
    const s: string = "abc"
    mut grid: Vec<Vec<i64>> = Vec.new(&arena, 2)
    grid.push(v)
    match op
        case 1 => println(v[i])
        case 2 =>
            v[i] = 9
            println(v[i])
        case 3 => println(s[i])
        case 4 => println(through(&v, i))
        case 5 => println(grid[0][i])
        case 6 => println(apply(i, fn(k: i64) -> i64
                return v[k]
            end))
        case 7 => println(elem<i64>(&v, i))
        case 8 => println(checked(v[i] * 2) ?? 0)
        case _ => println("no such op")
    end
end
EOF

"$BLITZC" "$SRC" "$TMP/b.c" > "$TMP/fe.log" 2>&1 || { cat "$TMP/fe.log"; fail "front end rejected the bounds program"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/b.c" -o "$TMP/b_O0" -O0 -lm -w || fail "gcc -O0 rejected the bounds program"
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/b.c" -o "$TMP/b_O2" -O2 -lm -w || fail "gcc -O2 rejected the bounds program"

# in range: <op> <index> <expected stdout>
ok() {
    for B in b_O0 b_O2; do
        OUT=$(printf '%s\n%s\n' "$1" "$2" | "$TMP/$B" 2>&1) || fail "$B op $1 index $2 stopped in range: $OUT"
        [ "$OUT" = "$3" ] || fail "$B op $1 index $2 printed '$OUT', want '$3'"
    done
}
# out of range: <op> <index> <expected stderr line>
stop() {
    for B in b_O0 b_O2; do
        # EVIDENCE(errors-bounds-stops): v[i] and s[i] out of range stop with that report; a test fails and the suite goes on
        ERR=$(printf '%s\n%s\n' "$1" "$2" | "$TMP/$B" 2>&1 >/dev/null) && fail "$B op $1 index $2 ran out of range without stopping"
        [ "$ERR" = "$3" ] || fail "$B op $1 index $2 reported '$ERR', want '$3'"
    done
}

ok 1 1 8
ok 1 2 7
stop 1 3 "bounds: v[i] (index 3, length 3) at $SRC:29"
stop 1 -1 "bounds: v[i] (index -1, length 3) at $SRC:29"
ok 2 0 9
stop 2 3 "bounds: v[i] (index 3, length 3) at $SRC:31"
ok 3 2 99
stop 3 3 "bounds: s[i] (index 3, length 3) at $SRC:33"
stop 3 -5 "bounds: s[i] (index -5, length 3) at $SRC:33"
ok 4 1 8
stop 4 7 "bounds: v[i] (index 7, length 3) at $SRC:7"
ok 5 1 8
stop 5 3 "bounds: grid[0][i] (index 3, length 3) at $SRC:35"
# inside a closure body, a generic instance, and `checked(...)` — which
# governs the ARITHMETIC around the access, never the access itself
ok 6 1 8
stop 6 3 "bounds: v[k] (index 3, length 3) at $SRC:37"
ok 7 2 7
stop 7 -1 "bounds: v[i] (index -1, length 3) at $SRC:15"
ok 8 1 16
stop 8 5 "bounds: v[i] (index 5, length 3) at $SRC:40"

# ── A `test` that indexes out of range fails THAT test; the next one runs ──
cat > "$TMP/iso.blz" <<'EOF'
fn pick(v: *Vec<i64>, i: i64) -> i64
    return v[i]
end

test "one reads in range"
    const v: Vec<i64> = Vec.filled(ambient, 2, 5)
    assertEq(pick(&v, 1), 5)?
end

test "two reads past the end"
    const v: Vec<i64> = Vec.filled(ambient, 2, 5)
    assertEq(pick(&v, 2), 5)?
end

test "three still runs"
    const s: string = "xy"
    assertEq(s[1], 121)?
end

test "at is the value form"
    const v: Vec<i64> = Vec.filled(ambient, 2, 5)
    assertErr<i64>(v.at(2))?
    const s: string = "xy"
    assertErr<u8>(s.at(2))?
end
EOF
"$BLITZC" "$TMP/iso.blz" "$TMP/iso.c" > "$TMP/fe2.log" 2>&1 || { cat "$TMP/fe2.log"; fail "front end rejected the test file"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/iso.c" -o "$TMP/iso" -O0 -lm -w || fail "gcc rejected the test file"
OUT=$("$TMP/iso" 2>&1); RC=$?
[ "$RC" -ne 0 ] || fail "a suite with an out-of-range test exited 0"
grep -qxF "test two reads past the end ... FAILED: bounds: v[i] (index 2, length 2) at $TMP/iso.blz:2" <<< "$OUT" \
    || fail "the out-of-range test did not fail with its site: $OUT"
grep -qxF "test three still runs ... ok" <<< "$OUT" || fail "the suite stopped at the out-of-range test: $OUT"
grep -qxF "test at is the value form ... ok" <<< "$OUT" || fail "v.at / s.at did not return Error: $OUT"
grep -qxF "test one reads in range ... ok" <<< "$OUT" || fail "the in-range test did not pass: $OUT"
exit 0
