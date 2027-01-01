#!/usr/bin/env bash
# A run-time test whose outcome is decided at compile time is not emitted
# (src/ovf_range.blz, OvfRange_decide; #391 rule 2): a divisor whose interval
# excludes 0 drops the zero test, one that excludes -1 drops the `MIN / -1`
# test, and a shift count in [0, width) drops the count tests — while every
# test whose condition can still hold is emitted unchanged and still stops the
# program at its line.
#
# Each governed line of the program below carries what its C must be:
#   `// PROVEN`        no failure path at all — every test decided, the
#                      operation emitted as C's own operator;
#   `// CALL <op> [d]` one call of the runtime's helper for the operator
#                      (`__blitz_ovf_<op>_<T>`, #391 rule 3) passed `d`, the
#                      tests decided (1 the divisor is never 0, 2 never -1, 4
#                      the count is in [0, width));
#   `// TESTS <n>`     the inline form of `checked` and `wrapping`, holding n
#                      failure paths (a signed `/` two, the zero divisor and
#                      `MIN / -1`).
# The C is read for that, which proves a decision both ways at once: a test
# decided away is passed as decided (or the operation has no check), and one
# still possible is not. Then the program runs at -O0 and at -O2 — an absent
# test leaves the C compiler free to reason about the arithmetic — and prints
# the exact value, or stops at the line with D2's message. Inputs that must
# not be folded are read from stdin.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
BLITZC="${1:-$REPO/build/blitzc}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$REPO" || fail "cannot cd to the repo"

SRC="$TMP/decided.blz"
cat > "$SRC" <<'EOF'
const TEN: i64 = 10
const k: i64 = 7

fn arg(arena: *Arena) -> i64
    const line: string = Stdin.readLine(arena, 64) ?? "0"
    return line.trim(arena).toInt() ?? 0
end

fn div_lit(x: i64) -> i64
    return x / 3                    // PROVEN
end

fn rem_lit(x: i64) -> i64
    return x % 7                    // PROVEN
end

fn div_minus1(x: i64) -> i64
    return x / -1                   // CALL div 1
end

fn rem_minus1(x: i64) -> i64
    return x % -1                   // CALL mod 1
end

fn div_var(x: i64, y: i64) -> i64
    return x / y                    // CALL div 0
end

fn rem_var(x: i64, y: i64) -> i64
    return x % y                    // CALL mod 0
end

fn div_const(x: i64) -> i64
    return x / TEN                  // PROVEN
end

fn div_shadow(x: i64, k: i64) -> i64
    return x / k                    // CALL div 0
end

fn div_for_pos(x: i64) -> i64
    mut s: i64 = 0
    for i in 1 .. 5
        const q: i64 = x / i        // PROVEN
        s = wrapping(s + q)
    end
    return s
end

fn div_for_zero(x: i64) -> i64
    mut s: i64 = 0
    for i in 0 .. 5
        const q: i64 = x / i        // CALL div 2
        s = wrapping(s + q)
    end
    return s
end

fn div_for_neg(x: i64) -> i64
    mut s: i64 = 0
    for i in -3 .. 0
        const q: i64 = x / i        // CALL div 1
        s = wrapping(s + q)
    end
    return s
end

fn div_u8(v: i64) -> u8
    const b: u8 = checked(v) ?? 0
    return b / 2                    // PROVEN
end

fn shl_lit(x: i64) -> i64
    return x << 3                   // CALL shl 4
end

fn shr_lit(x: i64) -> i64
    return x >> 3                   // CALL shr 4
end

fn shl_var(x: i64, c: i64) -> i64
    return x << c                   // CALL shl 0
end

fn shr_var(x: i64, c: i64) -> i64
    return x >> c                   // CALL shr 0
end

fn shr_for(x: i64) -> i64
    mut s: i64 = 0
    for c in 0 .. 64
        const q: i64 = x >> c       // CALL shr 4
        s = wrapping(s + q)
    end
    return s
end

fn wrap_div(x: i64) -> i64
    return wrapping(x / 3)          // TESTS 1
end

fn wrap_inner(x: i64, v: i64) -> i64
    const y: u8 = checked(v) ?? 0
    return wrapping(x / (y + 1))    // TESTS 1
end

fn checked_div(x: i64, y: i64) -> i64
    return checked(x / y) ?? -42    // TESTS 2
end

fn checked_lit(x: i64) -> i64
    return checked(x / 3) ?? -42    // PROVEN
end

fn div_then_add(x: i64) -> i64
    return x / 2 + 17               // PROVEN
end

fn rem_then_add(x: i64) -> i64
    return x % 1000 + 5             // PROVEN
end

fn div_then_mul(x: i64) -> i64
    return x / 2 * 3                // CALL mul
end

fn shr_huge(x: i64) -> i64
    const big: u64 = 9223372036854775900
    return x >> big                 // CALL shr 0
end

struct Counter
    n: i64
end

fn next(c: *Counter) -> i64
    c.n = c.n + 1
    return c.n
end

fn order_effect(x: i64) -> i64
    mut c: Counter = Counter { n: x }
    return next(&c) + c.n           // CALL add
end

fn order_stop(a: i64, b: i64) -> i64
    return a * 2 + b * 3            // ORDER
end

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    const op: i64 = arg(&a)
    const x: i64 = arg(&a)
    const y: i64 = arg(&a)
    match op
        case 1 => println(div_lit(x))
        case 2 => println(rem_lit(x))
        case 3 => println(div_minus1(x))
        case 4 => println(rem_minus1(x))
        case 5 => println(div_var(x, y))
        case 6 => println(rem_var(x, y))
        case 7 => println(div_const(x))
        case 8 => println(div_shadow(x, y))
        case 9 => println(div_for_pos(x))
        case 10 => println(div_for_zero(x))
        case 11 => println(div_for_neg(x))
        case 12 => println(div_u8(x))
        case 13 => println(shl_lit(x))
        case 14 => println(shr_lit(x))
        case 15 => println(shl_var(x, y))
        case 16 => println(shr_var(x, y))
        case 17 => println(shr_for(x))
        case 18 => println(wrap_div(x))
        case 19 => println(wrap_inner(x, y))
        case 20 => println(checked_div(x, y))
        case 21 => println(checked_lit(x))
        case 22 => println(div_then_add(x))
        case 23 => println(rem_then_add(x))
        case 24 => println(div_then_mul(x))
        case 25 => println(order_effect(x))
        case 26 => println(order_stop(x, y))
        case 27 => println(shr_huge(x))
        case _ => println("no such case")
    end
end
EOF

"$BLITZC" "$SRC" "$TMP/decided.c" > "$TMP/fe.log" 2>&1 || { cat "$TMP/fe.log"; fail "the front end rejected the program"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/decided.c" -o "$TMP/d_O0" -O0 -lm -w || fail "gcc -O0 rejected the program"
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/decided.c" -o "$TMP/d_O2" -O2 -lm -w || fail "gcc -O2 rejected the program"

# ── The emitted C: what each line's marker says ──────────────────────────
lines=0
while IFS=: read -r line text; do
    site="at $SRC:$line\""
    got=$(grep -oF "$site" "$TMP/decided.c" | wc -l)
    mark=$(sed -E 's|.*// ||' <<< "$text")
    case "$mark" in
        PROVEN)
            [ "$got" -eq 0 ] || fail "line $line is marked PROVEN but carries $got failure path(s):$text" ;;
        TESTS\ *)
            [ "$got" -eq "${mark#TESTS }" ] || fail "line $line emits $got failure path(s), its marker says ${mark#TESTS }:$text" ;;
        CALL\ *)
            read -r _ op d <<< "$mark"
            [ "$got" -eq 1 ] || fail "line $line carries $got failure path(s), not one helper call:$text"
            call=$(grep -F "$site" "$TMP/decided.c")
            grep -qE "__blitz_ovf_${op}_[a-z0-9]+(_[su])?\(" <<< "$call" || fail "line $line is not a call of the ${op} helper:$text
  $call"
            if [ -n "${d:-}" ]; then
                grep -qF ", $d, \"overflow: " <<< "$call" || fail "line $line does not pass $d as its decided tests:$text
  $call"
            fi ;;
        *) fail "line $line has an unknown marker: $mark" ;;
    esac
    lines=$((lines + 1))
done < <(grep -nE '// (PROVEN|CALL [a-z]+( [0-9]+)?|TESTS [0-9]+)$' "$SRC")
[ "$lines" -eq 26 ] || fail "the marked lines were not all found ($lines of 26)"

checks=0
# expect_value <op> <x> <y> <printed>
expect_value() {
    local out rc bin
    for bin in "$TMP/d_O0" "$TMP/d_O2"; do
        out=$(printf '%s\n' "$1" "$2" "$3" | "$bin" 2>&1); rc=$?
        [ "$rc" -eq 0 ] || fail "case $1 ($2, $3) stopped ($(basename "$bin")): $out"
        [ "$out" = "$4" ] || fail "case $1 ($2, $3) ($(basename "$bin")): got $out, want $4"
        checks=$((checks + 1))
    done
}
# expect_stop <op> <x> <y> <expr> <fn>: stops with D2's message at the marked line of <fn>
expect_stop() {
    local err rc bin line
    line=$(awk -v fn="fn $5(" 'index($0, fn) == 1 { inside = 1 } inside && /\/\/ (PROVEN|CALL|TESTS|ORDER)/ { print NR; exit }' "$SRC")
    for bin in "$TMP/d_O0" "$TMP/d_O2"; do
        printf '%s\n' "$1" "$2" "$3" | "$bin" > /dev/null 2> "$TMP/err"; rc=$?
        err=$(cat "$TMP/err")
        [ "$rc" -ne 0 ] || fail "case $1 ($2, $3) did not stop ($(basename "$bin"))"
        [ "$err" = "overflow: $4 at $SRC:$line" ] || fail "case $1 ($2, $3) ($(basename "$bin")): stderr
  got:  $err
  want: overflow: $4 at $SRC:$line"
        checks=$((checks + 1))
    done
}

MAX=9223372036854775807
MIN=-9223372036854775808
expect_value 1 $MIN 0 -3074457345618258602
expect_value 1 -7 0 -2
expect_value 2 -8 0 -1
expect_value 2 $MIN 0 -1
expect_value 3 5 0 -5
expect_stop 3 $MIN 0 "x / -1" div_minus1
expect_value 4 $MIN 0 0
expect_value 4 9 0 0
expect_value 5 9 2 4
expect_stop 5 9 0 "x / y" div_var
expect_stop 5 $MIN -1 "x / y" div_var
expect_value 6 $MIN -1 0
expect_stop 6 9 0 "x % y" rem_var
expect_value 7 $MAX 0 922337203685477580
expect_value 8 9 2 4
expect_stop 8 9 0 "x / k" div_shadow
expect_value 9 12 0 25
expect_stop 10 12 0 "x / i" div_for_zero
expect_value 11 12 0 -22
expect_stop 11 $MIN 0 "x / i" div_for_neg
expect_value 12 255 0 127
expect_value 13 5 0 40
expect_value 13 -5 0 -40
expect_stop 13 $((1 << 61)) 0 "x << 3" shl_lit
expect_value 14 -9 0 -2
expect_value 14 $MIN 0 -1152921504606846976
expect_value 15 1 62 4611686018427387904
expect_stop 15 1 64 "x << c" shl_var
expect_stop 15 1 -1 "x << c" shl_var
expect_value 16 -1 70 -1
expect_stop 16 1 -1 "x >> c" shr_var
expect_value 17 -1 0 -64
expect_value 18 $MIN 0 -3074457345618258602
expect_value 19 9 2 3
expect_stop 19 9 255 "x / (y + 1)" wrap_inner
expect_value 20 9 0 -42
expect_value 20 $MIN -1 -42
expect_value 21 9 0 3
expect_value 22 $MAX 0 4611686018427387920
expect_value 22 $MIN 0 -4611686018427387887
expect_value 23 -12345 0 -340
expect_stop 24 $MAX 0 "x / 2 * 3" div_then_mul
expect_value 24 10 0 15
# Operands are evaluated left to right, as Blitz states: the call's left operand
# writes what its right one reads, and of two stops the left one is reported.
expect_value 25 10 0 22
expect_stop 26 $MAX $MAX "a * 2" order_stop
# A u64 count past 2^63 is the huge count it is — the exact floor — never a
# negative count that would stop.
expect_value 27 -5 0 -1
expect_value 27 5 0 0

echo "PASS: $lines lines emit exactly the tests their divisor or count leaves possible — as helper calls in the default mode; $checks runs print the exact value or stop at the line"
