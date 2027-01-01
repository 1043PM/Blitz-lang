#!/usr/bin/env bash
# Every integer operation produces its exact result or stops the program at that
# line (R63 D1/D2): `+ - *`, unary `-`, `/` and `%` (a zero divisor and
# MIN / -1), `<<` (a count of at least the width, a shifted-out bit, a negative
# count) and `>>` (a negative count) — at the operation's OWN width, for every
# integer type, in every build.
#
# Needs the api_test shape rather than a `test` block: the subject is a process
# that stops — its exit status and its stderr — and the same program built at
# -O0 and -O2 must stop at the same site. Operands are read from stdin so gcc
# cannot fold the operation away.
#
# Each case also has a neighbour at the same boundary that FITS and must print
# its exact value: an abort that fired on every input would pass the first half.
# EVIDENCE(perf-checks): an integer operation stops the same at -O0 and -O2
# EVIDENCE(readme-arith-exact): each integer operation at each width gives its exact result or stops, at -O0 and -O2
# EVIDENCE(contrib-stops): an inexact operation stops at its line
# EVIDENCE(roadmap-values): a mistake in the program, an operation without its exact result, stops it at its line
# EVIDENCE(card-exact): plain integer arithmetic is exact or stops at its line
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

# ── One program: a function per width, an op code per operation ─────────────
# The input's low bits are the operand (`wrapping(x)`), so a u64 operand past
# 2^63 is written as the negative i64 with the same bits.
SRC="$TMP/ovf.blz"
{
    echo 'fn arg(arena: *Arena) -> i64'
    echo '    const line: string = Stdin.readLine(arena, 64) ?? "0"'
    echo '    return line.trim(arena).toInt() ?? 0'
    echo 'end'
    for T in i8 u8 i16 u16 i32 u32 i64 u64; do
        echo ''
        echo "fn run_$T(op: i64, x: i64, y: i64, c: i64)"
        if [ "$T" = i64 ]; then
            echo "    const a: $T = x"
            echo "    const b: $T = y"
        else
            echo "    const a: $T = wrapping(x)"
            echo "    const b: $T = wrapping(y)"
        fi
        echo '    match op'
        echo '        case 1 => println(a + b)'
        echo '        case 2 => println(a - b)'
        echo '        case 3 => println(a * b)'
        echo '        case 4 => println(-a)'
        echo '        case 5 => println(a / b)'
        echo '        case 6 => println(a % b)'
        echo '        case 7 => println(a << c)'
        echo '        case 8 => println(a >> c)'
        echo '        case _ => println("no such op")'
        echo '    end'
        echo 'end'
    done
    echo ''
    echo 'fn main()'
    echo '    mut arena = Arena.new(4096)'
    echo '    defer arena.destroy()'
    echo '    const w: i64 = arg(&arena)'
    echo '    const op: i64 = arg(&arena)'
    echo '    const x: i64 = arg(&arena)'
    echo '    const y: i64 = arg(&arena)'
    echo '    const c: i64 = arg(&arena)'
    echo '    match w'
    n=1
    for T in i8 u8 i16 u16 i32 u32 i64 u64; do
        echo "        case $n => run_$T(op, x, y, c)"
        n=$((n + 1))
    done
    echo '        case _ => println("no such width")'
    echo '    end'
    echo 'end'
} > "$SRC"

"$BLITZC" "$SRC" "$TMP/ovf.c" > "$TMP/fe.log" 2>&1 || { cat "$TMP/fe.log"; fail "front end rejected the overflow program"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/ovf.c" -o "$TMP/ovf_O0" -O0 -lm -w || fail "gcc -O0 rejected the overflow program"
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/ovf.c" -o "$TMP/ovf_O2" -O2 -lm -w || fail "gcc -O2 rejected the overflow program"

# The source line of operation <op> inside run_<T>.
op_line() {
    awk -v fn="fn run_$1(" -v pat="case $2 => " '
        index($0, fn) == 1 { inside = 1 }
        inside && index($0, pat) { print NR; exit }' "$SRC"
}
op_text() {
    case "$1" in
        1) echo "a + b" ;; 2) echo "a - b" ;; 3) echo "a * b" ;; 4) echo "-a" ;;
        5) echo "a / b" ;; 6) echo "a % b" ;; 7) echo "a << c" ;; 8) echo "a >> c" ;;
    esac
}
width_code() {
    case "$1" in
        i8) echo 1 ;; u8) echo 2 ;; i16) echo 3 ;; u16) echo 4 ;;
        i32) echo 5 ;; u32) echo 6 ;; i64) echo 7 ;; u64) echo 8 ;;
    esac
}

checks=0
# expect_abort <T> <op> <x> <y> <count>
expect_abort() {
    local T="$1" op="$2" want out err rc bin
    want="overflow: $(op_text "$op") at $SRC:$(op_line "$T" "$op")"
    for bin in "$TMP/ovf_O0" "$TMP/ovf_O2"; do
        printf '%s\n' "$(width_code "$T")" "$op" "$3" "$4" "$5" | "$bin" > "$TMP/out" 2> "$TMP/err"; rc=$?
        out=$(cat "$TMP/out"); err=$(cat "$TMP/err")
        [ "$rc" -ne 0 ] || fail "$T $(op_text "$op") with ($3, $4, $5) did not stop ($(basename "$bin")); printed: $out"
        # EVIDENCE(errors-overflow-stops): each integer operation stops at its line, zero divisor and shift count included
        [ "$err" = "$want" ] || fail "$T $(op_text "$op") with ($3, $4, $5) ($(basename "$bin")): stderr
  got:  $err
  want: $want"
        [ -z "$out" ] || fail "$T $(op_text "$op") with ($3, $4, $5) printed a value before stopping: $out"
        checks=$((checks + 1))
    done
}
# expect_value <T> <op> <x> <y> <count> <printed>
expect_value() {
    local T="$1" op="$2" out rc bin
    for bin in "$TMP/ovf_O0" "$TMP/ovf_O2"; do
        out=$(printf '%s\n' "$(width_code "$T")" "$op" "$3" "$4" "$5" | "$bin" 2>&1); rc=$?
        [ "$rc" -eq 0 ] || fail "$T $(op_text "$op") with ($3, $4, $5) stopped but fits ($(basename "$bin")): $out"
        [ "$out" = "$6" ] || fail "$T $(op_text "$op") with ($3, $4, $5) ($(basename "$bin")): got $out, want $6"
        checks=$((checks + 1))
    done
}

# ── Signed widths: MAX + 1, MIN - 1, MAX * 2, -MIN, x / 0, MIN / -1, x % 0,
#    1 << width, a shifted-out bit, negative counts ────────────────────────────
# signed_cases <T> <width> <MAX> <MIN> <2^(width-2)>
signed_cases() {
    local T="$1" W="$2" MAX="$3" MIN="$4" Q="$5"
    expect_abort "$T" 1 "$MAX" 1 0;       expect_value "$T" 1 "$((MAX - 1))" 1 0 "$MAX"
    expect_abort "$T" 2 "$MIN" 1 0;       expect_value "$T" 2 "$((MIN + 1))" 1 0 "$MIN"
    expect_abort "$T" 3 "$MAX" 2 0;       expect_value "$T" 3 "$((Q - 1))" 2 0 "$(( (Q - 1) * 2 ))"
    expect_abort "$T" 4 "$MIN" 0 0;       expect_value "$T" 4 "$MAX" 0 0 "-$MAX"
    expect_abort "$T" 5 7 0 0;            expect_value "$T" 5 "$MIN" 1 0 "$MIN"
    expect_abort "$T" 5 "$MIN" -1 0
    expect_abort "$T" 6 7 0 0;            expect_value "$T" 6 "$MIN" -1 0 0
    expect_abort "$T" 7 1 0 "$W";         expect_value "$T" 7 1 0 "$((W - 2))" "$Q"
    expect_abort "$T" 7 "$Q" 0 1         # the sign bit is a bit: Q << 1 is MAX + 1
    expect_abort "$T" 7 1 0 -1
    expect_abort "$T" 8 1 0 -1;           expect_value "$T" 8 -1 0 "$W" -1
}
# unsigned_cases <T> <width> <MAX printed> <MAX as input bits> <2^(width-1) as
#                input bits> <2^(width-1) printed> <2^(width-1) - 1 as input>
#                <(2^(width-1) - 1) * 2 printed>
unsigned_cases() {
    local T="$1" W="$2" MAX="$3" MAXB="$4" HB="$5" HP="$6" MX="$7" MP="$8"
    expect_abort "$T" 1 "$MAXB" 1 0;      expect_value "$T" 1 "$((MAXB - 1))" 1 0 "$MAX"
    expect_abort "$T" 2 0 1 0;            expect_value "$T" 2 1 1 0 0
    expect_abort "$T" 3 "$HB" 2 0;        expect_value "$T" 3 "$MX" 2 0 "$MP"
    expect_abort "$T" 4 1 0 0;            expect_value "$T" 4 0 0 0 0
    expect_abort "$T" 5 7 0 0;            expect_value "$T" 5 7 2 0 3
    expect_abort "$T" 6 7 0 0;            expect_value "$T" 6 7 2 0 1
    expect_abort "$T" 7 1 0 "$W"
    expect_abort "$T" 7 "$HB" 0 1;        expect_value "$T" 7 1 0 "$((W - 1))" "$HP"
    expect_abort "$T" 7 1 0 -1
    expect_abort "$T" 8 1 0 -1;           expect_value "$T" 8 "$MAXB" 0 "$W" 0
}
signed_cases i8  8  127 -128 64
signed_cases i16 16 32767 -32768 16384
signed_cases i32 32 2147483647 -2147483648 1073741824
signed_cases i64 64 9223372036854775807 -9223372036854775808 4611686018427387904
unsigned_cases u8  8  255 255 128 128 127 254
unsigned_cases u16 16 65535 65535 32768 32768 32767 65534
unsigned_cases u32 32 4294967295 4294967295 2147483648 2147483648 2147483647 4294967294
unsigned_cases u64 64 18446744073709551615 -1 -9223372036854775808 9223372036854775808 9223372036854775807 18446744073709551614

# ── A form around a call does not govern the callee: a closure body's own
#    arithmetic is exact-or-abort, and names its own line ───────────────────────
cat > "$TMP/clo.blz" <<'EOF'
import "std/math.blz"

fn apply(x: i64, body: fn(i64) -> i64) -> i64
    return body(x)
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    const line: string = Stdin.readLine(&arena, 64) ?? "0"
    const m: i64 = line.trim(&arena).toInt() ?? 0
    const r: Result<i64> = checked(apply(m, fn(n: i64) -> i64
        return n + 1
    end) + 0)
    println(r.ok)
    const minus: i64 = 0 - m - 2
    println(abs<i64>(minus))
end
EOF
"$BLITZC" "$TMP/clo.blz" "$TMP/clo.c" > "$TMP/fe2.log" 2>&1 || { cat "$TMP/fe2.log"; fail "front end rejected the closure program"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/clo.c" -o "$TMP/clo" -O0 -lm -w || fail "gcc rejected the closure program"
ERR=$(echo 9223372036854775807 | "$TMP/clo" 2>&1 >/dev/null); RC=$?
[ "$RC" -ne 0 ] || fail "a closure body's overflow under a checked(...) around the call did not stop the program"
[ "$ERR" = "overflow: n + 1 at $TMP/clo.blz:13" ] || fail "closure-body overflow named the wrong site: $ERR"
# …and a generic instance's arithmetic names the TEMPLATE's file: abs(i64 MIN)
# has no i64 answer, and the `-x` that fails is in std/math.blz.
OUT=$(echo 9223372036854775806 | "$TMP/clo" 2>"$TMP/err2"); RC=$?
[ "$RC" -ne 0 ] || fail "abs(i64 MIN) did not stop the program (printed: $OUT)"
grep -qE '^overflow: -x at .*std/math\.blz:[0-9]+$' "$TMP/err2" || fail "abs(i64 MIN) named the wrong site: $(cat "$TMP/err2")"

# ── Constant arithmetic is folded, never computed in C's int ────────────────
cat > "$TMP/fold.blz" <<'EOF'

fn main()
    const x: i64 = 5 * 1000000000
    println(x)
    match 5 * 1000000000
        case 5000000000 => println("5000000000 arm")
        case _          => println("wrong arm")
    end
end
EOF
"$BLITZC" "$TMP/fold.blz" "$TMP/fold.c" > "$TMP/fe3.log" 2>&1 || { cat "$TMP/fe3.log"; fail "front end rejected the constant program"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/fold.c" -o "$TMP/fold" -O0 -lm -w || fail "gcc rejected the constant program"
OUT=$("$TMP/fold" 2>&1)
[ "$OUT" = "5000000000
5000000000 arm" ] || fail "a literal-only product was computed in C's int: $OUT"
# The folded constants carry no runtime check: main's body names no overflow builtin.
grep -q '__builtin_' < <(awk '/^int main\(/,/^}/' "$TMP/fold.c") && fail "a constant product generated a runtime check"

echo "PASS api_test_overflow_abort.sh ($checks checks)"
