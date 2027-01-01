#!/usr/bin/env bash
# An overflow check is left out only where a range proof shows it cannot fire
# (src/ovf_range.blz, R63 D6 v2). An elided check that was needed is a
# silent wrong answer, so this battery is mostly the other direction: loops at
# type boundaries, counters written twice, written after the loop, written
# through a pointer or from a closure, nested and re-entered loops, `continue`,
# a shadowing parameter, a guarded loop that starts past its bound — each must
# KEEP its check, and the run must stop at that line. Facts are about a
# binding, not a name (ASTNode.binding_id): two loops or two `const`s of one
# name in sibling blocks each keep their own (PROVEN), and a binding that
# shadows a proven one inside it is another variable (KEPT).
#
# Two assertions per case, both read off the source rather than a list here:
#   - the emitted C holds an overflow check for every line marked `// KEPT`,
#     and none for a line marked `// PROVEN` (the proof fired — non-vacuous);
#   - the program stops at the KEPT line with D2's message, or prints the exact
#     value where the proof holds — at -O0 and at -O2, since an elided check
#     leaves the C compiler free to reason about the arithmetic.
# Bounds that must not be folded are read from stdin.
# EVIDENCE(src-codegen): a check is left out only where a range proof shows that it cannot fire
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

SRC="$TMP/elide.blz"
cat > "$SRC" <<'EOF'
fn arg(arena: *Arena) -> i64
    const line: string = Stdin.readLine(arena, 64) ?? "0"
    return line.trim(arena).toInt() ?? 0
end

fn apply(x: i64, body: fn(i64) -> i64) -> i64
    return body(x)
end

fn twice(body: fn(i64) -> i64) -> i64
    return body(1) + body(2)
end

fn bump(p: *u8)
    raw(p[0]) = raw(p[0]) + 1
end

fn c_u8_255() -> u8
    mut k: u8 = 0
    for i in 0 .. 255
        k = k + 1        // PROVEN
    end
    return k
end

fn c_u8_256() -> u8
    mut k: u8 = 0
    for i in 0 .. 256
        k = k + 1        // KEPT
    end
    return k
end

fn c_u8_n(n: i64) -> u8
    mut k: u8 = 0
    for i in 0 .. n
        k = k + 1        // KEPT
    end
    return k
end

fn c_near_max(a: i64, b: i64) -> i64
    mut last: i64 = 0
    for i in a .. b
        last = i + 1     // PROVEN
    end
    return last
end

fn c_near_max_two(a: i64, b: i64) -> i64
    mut last: i64 = 0
    for i in a .. b
        last = i + 2     // KEPT
    end
    return last
end

fn c_neg_const() -> i64
    mut s: i64 = 0
    for i in -5 .. 5
        s = i - 1        // PROVEN
    end
    return s
end

fn c_neg_n(a: i64, b: i64) -> i64
    mut s: i64 = 0
    for i in a .. b
        s = i - 1        // KEPT
    end
    return s
end

fn c_twice_per_iter() -> u8
    mut k: u8 = 1
    for i in 0 .. 200
        k = k + 1        // KEPT
        k = k + 1        // KEPT
    end
    return k
end

fn c_after_loop() -> u8
    mut k: u8 = 0
    for i in 0 .. 200
        k = k + 1        // KEPT
    end
    k = k + 100          // KEPT
    return k
end

fn c_nested_fits() -> u8
    mut k: u8 = 0
    for i in 0 .. 15
        for j in 0 .. 17
            k = k + 1    // PROVEN
        end
    end
    return k
end

fn c_nested_over() -> u8
    mut k: u8 = 0
    for i in 0 .. 16
        for j in 0 .. 16
            k = k + 1    // KEPT
        end
    end
    return k
end

fn c_outer(n: i64) -> u8
    mut k: u8 = 0
    for o in 0 .. n
        for i in 0 .. 200
            k = k + 1    // KEPT
        end
    end
    return k
end

fn c_continue() -> u8
    mut i: i64 = 0
    mut k: u8 = 0
    loop
        if i >= 10 break end
        k = k + 1        // KEPT
        if k > 0 continue end
        i = i + 1        // KEPT
    end
    return k
end

fn c_break() -> u8
    mut k: u8 = 0
    for i in 0 .. 255
        if i == 100 break end
        k = k + 1        // PROVEN
    end
    return k
end

fn c_closure() -> u8
    mut k: u8 = 0
    for i in 0 .. 128
        const r: i64 = twice(fn(x: i64) -> i64
            k = k + 1    // KEPT
            return x
        end)
    end
    return k
end

fn c_eq_past() -> u8
    mut i: u8 = 250
    loop
        if i == 100 break end
        i = i + 1        // KEPT
    end
    return i
end

fn c_eq_meets() -> u8
    mut i: u8 = 0
    loop
        if i == 255 break end
        i = i + 1        // PROVEN
    end
    return i
end

fn c_ge_guard(n: i64) -> i64
    mut i: i64 = 0
    mut s: i64 = 0
    loop
        if i >= n break end
        s = i + 1        // PROVEN
        i = i + 1        // PROVEN
    end
    return s
end

fn c_shadow(m: i64) -> i64
    mut r: i64 = 0
    for i in 0 .. 3
        r = apply(m, fn(i: i64) -> i64
            return i + 1     // KEPT
        end)
    end
    return r
end

fn c_sibling_over(m: i64) -> i64
    mut s: i64 = 0
    for i in 0 .. 3
        s = i + 1            // PROVEN
    end
    for i in m - 1 .. m
        s = i + 2            // KEPT
    end
    return s
end

fn c_shadow_block(m: i64) -> i64
    mut r: i64 = 0
    for i in 0 .. 3
        r = i + 1            // PROVEN
        if r > 0
            const i: i64 = m
            r = i + 1        // KEPT
        end
    end
    return r
end

fn c_sibling_const(m: i64) -> i64
    mut r: i64 = 0
    if m > 0
        const x: i64 = 5
        r = x * 2            // PROVEN
    end
    if m > 1
        const x: i64 = m
        r = x * 2            // KEPT
    end
    return r
end

fn c_dec_fits() -> u8
    mut k: u8 = 10
    for i in 0 .. 10
        k = k - 1        // PROVEN
    end
    return k
end

fn c_dec_over() -> u8
    mut k: u8 = 10
    for i in 0 .. 11
        k = k - 1        // KEPT
    end
    return k
end

fn c_address() -> u8
    mut k: u8 = 0
    for i in 0 .. 200
        bump(&k)
        k = k + 1        // KEPT
    end
    return k
end

fn c_monte(n: i64) -> i64
    const N: i64 = 1000
    mut inside: i64 = 0
    for i in 0 .. N
        if (i * 7 + n) % 3 == 0
            inside = inside + 1      // PROVEN
        end
    end
    return inside
end

fn c_sum_induction() -> i64
    const N = 100000000
    mut s: i64 = 0
    mut i: i64 = 0
    loop
        if i == N break end
        s = s + i        // PROVEN
        i = i + 1        // PROVEN
    end
    return s
end

fn c_sum_values(x: i64) -> i64
    mut s: i64 = 0
    for i in 0 .. 3
        s = s + x        // KEPT
    end
    return s
end

fn c_shadow_match(m: i64) -> i64
    mut r: i64 = 0
    for i in 0 .. 3
        const res: Result<i64> = Ok<i64>(m)
        match res
            case Ok(i) => r = i + 1         // KEPT
            case Error(e) => r = 0
        end
    end
    return r
end

fn c_eq_param(p: u8) -> u8
    mut i: u8 = p
    loop
        if i == 100 break end
        i = i + 1        // KEPT
    end
    return i
end

fn c_ge_near(a: i64, n: i64) -> i64
    mut i: i64 = a
    mut s: i64 = 0
    loop
        if i >= n break end
        s = i + 2        // KEPT
        i = i + 1        // PROVEN
    end
    return s
end

fn c_guard_count_fits() -> u8
    mut i: i64 = 0
    mut k: u8 = 0
    loop
        if i >= 255 break end
        k = k + 1        // PROVEN
        i = i + 1        // PROVEN
    end
    return k
end

fn c_guard_count_over() -> u8
    mut i: i64 = 0
    mut k: u8 = 0
    loop
        if i > 255 break end
        k = k + 1        // KEPT
        i = i + 1        // PROVEN
    end
    return k
end

fn c_defer() -> u8
    mut i: u8 = 250
    loop
        if i >= 255 break end
        defer println(i + 1)     // KEPT
        i = i + 1        // PROVEN
    end
    return i
end

// A mask bounds its result by the non-negative operand, whatever the other is:
// `(x >> 8) & 63` is in [0, 63] for any x, so the arithmetic on it fits.
fn c_mask(x: i64) -> i64
    const s: i64 = x >> 8
    const g: i64 = s & 63
    const fx: i64 = x & 255
    return (g + 1) * (256 - fx)        // PROVEN
end

// An operand with no bound at all (a u64) still yields a bounded mask.
fn c_mask_u64(x: u64) -> u64
    const m: u64 = x & 1023
    return m * 1000        // PROVEN
end

// `|` and `^` of non-negatives stay under the next all-ones mask: 255 here.
fn c_or_xor(x: i64) -> u8
    const a: i64 = x & 240
    const b: i64 = x & 15
    const o: i64 = a | b
    const e: i64 = a ^ b
    const sum: i64 = o + e        // PROVEN
    return wrapping(sum - o)
end

// Two operands that can both be negative bound nothing: the sign bit survives.
fn c_mask_signed(x: i64, y: i64) -> i64
    const m: i64 = x & y
    return m - 1        // KEPT
end

generic fn c_generic<T>(start: T) -> T
    mut k: T = start
    for i in 0 .. 300
        k = k + 1        // KEPT
    end
    return k
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    const op: i64 = arg(&arena)
    const x: i64 = arg(&arena)
    const y: i64 = arg(&arena)
    match op
        case 1 => println(c_u8_255())
        case 2 => println(c_u8_256())
        case 3 => println(c_u8_n(x))
        case 4 => println(c_near_max(x, y))
        case 5 => println(c_near_max_two(x, y))
        case 6 => println(c_neg_const())
        case 7 => println(c_neg_n(x, y))
        case 8 => println(c_twice_per_iter())
        case 9 => println(c_after_loop())
        case 10 => println(c_nested_fits())
        case 11 => println(c_nested_over())
        case 12 => println(c_outer(x))
        case 13 => println(c_continue())
        case 14 => println(c_break())
        case 15 => println(c_closure())
        case 16 => println(c_eq_past())
        case 17 => println(c_eq_meets())
        case 18 => println(c_ge_guard(x))
        case 19 => println(c_shadow(x))
        case 20 => println(c_dec_fits())
        case 21 => println(c_dec_over())
        case 22 => println(c_address())
        case 23 => println(c_monte(x))
        case 24 => println(c_sum_induction())
        case 25 => println(c_sum_values(x))
        case 26 => println(c_shadow_match(x))
        case 27 => println(c_eq_param(wrapping(x)))
        case 28 => println(c_ge_near(x, y))
        case 29 => println(c_generic<i64>(x))
        case 30 => println(c_generic<u8>(wrapping(x)))
        case 31 => println(c_guard_count_fits())
        case 32 => println(c_guard_count_over())
        case 33 => println(c_defer())
        case 34 => println(c_mask(x))
        case 35 => println(c_mask_u64(wrapping(x)))
        case 36 => println(c_or_xor(x))
        case 37 => println(c_mask_signed(x, y))
        case 38 => println(c_sibling_over(x))
        case 39 => println(c_shadow_block(x))
        case 40 => println(c_sibling_const(x))
        case _ => println("no such case")
    end
end
EOF

"$BLITZC" "$SRC" "$TMP/elide.c" > "$TMP/fe.log" 2>&1 || { cat "$TMP/fe.log"; fail "front end rejected the elision program"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/elide.c" -o "$TMP/el_O0" -O0 -lm -w || fail "gcc -O0 rejected the elision program"
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/elide.c" -o "$TMP/el_O2" -O2 -lm -w || fail "gcc -O2 rejected the elision program"

# ── The emitted C: a check at every KEPT line, none at a PROVEN line ─────────
kept=0; proven=0
while IFS=: read -r line text; do
    if grep -q '// KEPT' <<< "$text"; then
        grep -qF "at $SRC:$line\"" "$TMP/elide.c" || fail "line $line is marked KEPT but its check was elided:$text"
        kept=$((kept + 1))
    else
        grep -qF "at $SRC:$line\"" "$TMP/elide.c" && fail "line $line is marked PROVEN but still carries a check:$text"
        proven=$((proven + 1))
    fi
done < <(grep -nE '// (KEPT|PROVEN)$' "$SRC")
[ "$kept" -ge 28 ] && [ "$proven" -ge 23 ] || fail "the marked lines were not all found (kept $kept, proven $proven)"

# The line of the <n>th (default first) `// KEPT` marker inside function <fn>.
kept_line() {
    awk -v fn="fn $1[(<]" -v want="${2:-1}" '
        $0 ~ fn { inside = 1 }
        inside && /\/\/ KEPT$/ { seen++; if (seen == want) { print NR; exit } }' "$SRC"
}

checks=0
# expect_value <op> <x> <y> <printed>
expect_value() {
    local out rc bin
    for bin in "$TMP/el_O0" "$TMP/el_O2"; do
        out=$(printf '%s\n' "$1" "$2" "$3" | "$bin" 2>&1); rc=$?
        [ "$rc" -eq 0 ] || fail "case $1 ($2, $3) stopped where it fits ($(basename "$bin")): $out"
        [ "$out" = "$4" ] || fail "case $1 ($2, $3) ($(basename "$bin")): got $out, want $4"
        checks=$((checks + 1))
    done
}
# expect_abort <op> <x> <y> <fn> <expr> [<nth KEPT marker in fn>]
expect_abort() {
    local out err rc bin want
    want="overflow: $5 at $SRC:$(kept_line "$4" "${6:-1}")"
    for bin in "$TMP/el_O0" "$TMP/el_O2"; do
        printf '%s\n' "$1" "$2" "$3" | "$bin" > "$TMP/out" 2> "$TMP/err"; rc=$?
        out=$(cat "$TMP/out"); err=$(cat "$TMP/err")
        [ "$rc" -ne 0 ] || fail "case $1 ($2, $3) did not stop ($(basename "$bin")); printed: $out"
        [ "$err" = "$want" ] || fail "case $1 ($2, $3) ($(basename "$bin")): stderr
  got:  $err
  want: $want"
        checks=$((checks + 1))
    done
}

MAX=9223372036854775807
MIN=-9223372036854775808
expect_value 1 0 0 255
expect_abort 2 0 0 c_u8_256 "k + 1"
expect_value 3 255 0 255
expect_abort 3 256 0 c_u8_n "k + 1"
expect_value 4 $((MAX - 3)) $MAX $MAX
expect_abort 5 $((MAX - 3)) $MAX c_near_max_two "i + 2"
expect_value 5 0 5 6
expect_value 6 0 0 3
expect_abort 7 $MIN $((MIN + 2)) c_neg_n "i - 1"
expect_abort 8 0 0 c_twice_per_iter "k + 1"
expect_abort 9 0 0 c_after_loop "k + 100" 2
expect_value 10 0 0 255
expect_abort 11 0 0 c_nested_over "k + 1"
expect_value 12 1 0 200
expect_abort 12 2 0 c_outer "k + 1"
expect_abort 13 0 0 c_continue "k + 1"
expect_value 14 0 0 100
expect_abort 15 0 0 c_closure "k + 1"
expect_abort 16 0 0 c_eq_past "i + 1"
expect_value 17 0 0 255
expect_value 18 5 0 5
expect_value 18 0 0 0
expect_abort 19 $MAX 0 c_shadow "i + 1"
expect_value 20 0 0 0
expect_abort 21 0 0 c_dec_over "k - 1"
expect_abort 22 0 0 c_address "k + 1"
expect_value 23 1 0 333
expect_value 24 0 0 4999999950000000
expect_abort 25 $((MAX / 2)) 0 c_sum_values "s + x"
expect_abort 26 $MAX 0 c_shadow_match "i + 1"
expect_value 26 41 0 42
expect_value 38 5 0 6
expect_abort 38 $MAX 0 c_sibling_over "i + 2"
expect_value 39 41 0 42
expect_abort 39 $MAX 0 c_shadow_block "i + 1"
expect_value 40 1 0 10
expect_value 40 7 0 14
expect_abort 40 $MAX 0 c_sibling_const "x * 2"
expect_value 27 7 0 100
expect_abort 27 250 0 c_eq_param "i + 1"
expect_value 28 $((MAX - 3)) $((MAX - 1)) $MAX
expect_abort 28 $((MAX - 2)) $MAX c_ge_near "i + 2"
# One template, two instantiations: the u8 one stops where the i64 one fits.
expect_value 29 0 0 300
expect_abort 30 0 0 c_generic "k + 1"
# A guarded loop runs exactly as many passes as values of `i` pass the guard.
expect_value 31 0 0 255
expect_abort 32 0 0 c_guard_count_over "k + 1"
# A deferred expression runs at the end of the pass, after `i` has moved on.
expect_abort 33 0 0 c_defer "i + 1"
# A mask's bound is exact: the largest product is at x = 0x3F00 (g = 63, fx = 0).
expect_value 34 16128 0 16384
expect_value 34 -1 0 64
expect_value 35 -1 0 1023000
expect_value 36 -1 0 255
expect_abort 37 $MIN $MIN c_mask_signed "m - 1"

echo "PASS api_test_overflow_elision.sh ($kept kept + $proven proven sites, $checks runs)"
