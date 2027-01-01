#!/usr/bin/env bash
# The range pass's fact for a written local (OvfRange_join, src/ovf_range.blz):
# a local nothing points at holds, wherever it is in scope, its initializer's
# value or the value of one of its writes, so it lies in the hull of their
# intervals. An elided check that was needed is a silent wrong answer, so every
# cell of the grid — where the writes are × operation × what a write's value
# is read from — is a pair: a case whose check must be left out (`// PROVEN`),
# and a near miss one step past it whose check must stay (`// KEPT`) and stop
# the program at that line when driven there. The near misses include each way
# the fact is withdrawn: a write that reads the local itself (directly or
# through another local), a pointer to it, a closure that writes it, and a
# write whose value is bounded only over one stretch of a loop's body. A use
# above a write reads the write's value as the walk read it at the write, on a
# second walk of the declaration.
#
# Two assertions per case, both read off the source rather than a list here:
#   - the emitted C holds an overflow check for every line marked `// KEPT`,
#     and none for a line marked `// PROVEN` (the proof fired — non-vacuous);
#   - the program stops at the KEPT line with the overflow message, or prints
#     the exact value where the proof holds — at -O0 and at -O2, since an
#     elided check leaves the C compiler free to reason about the arithmetic.
# Values that must not be folded are read from stdin.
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

SRC="$TMP/join.blz"
cat > "$SRC" <<'EOF'
fn arg(arena: *Arena) -> i64
    const line: string = Stdin.readLine(arena, 64) ?? "0"
    return line.trim(arena).toInt() ?? 0
end

fn apply(x: u8, body: fn(u8) -> u8) -> u8
    return body(x)
end

fn poke(p: *u8, v: u8)
    raw(p[0]) = v
end

// ── One write in a branch ──────────────────────────────────────────────────

fn j_if(x: u8) -> u8
    mut d: u8 = 0
    if x > 9
        d = 55
    end
    return d + 200                   // PROVEN
end

fn j_if_miss(x: u8) -> u8
    mut d: u8 = 0
    if x > 9
        d = 56
    end
    return d + 200                   // KEPT
end

// The initializer is one of the values.
fn j_init_miss(x: u8) -> u8
    mut d: u8 = 56
    if x > 9
        d = 0
    end
    return d + 200                   // KEPT
end

// ── Every arm of a chain ───────────────────────────────────────────────────

fn j_chain(x: u8) -> u8
    mut d: u8 = 1
    if x == 1
        d = 2
    elif x == 2
        d = 3
    else
        d = 4
    end
    return d + 251                   // PROVEN
end

// The large value is in a middle arm, not the last write.
fn j_chain_miss(x: u8) -> u8
    mut d: u8 = 1
    if x == 1
        d = 2
    elif x == 2
        d = 5
    else
        d = 4
    end
    return d + 251                   // KEPT
end

fn j_match(x: u8) -> u8
    mut d: u8 = 0
    match x
        case 1 => d = 20
        case 2 => d = 55
        case _ => d = 7
    end
    return d + 200                   // PROVEN
end

fn j_match_miss(x: u8) -> u8
    mut d: u8 = 0
    match x
        case 1 => d = 20
        case 2 => d = 56
        case _ => d = 7
    end
    return d + 200                   // KEPT
end

// ── No initializer: only the writes (L006: no read sees the slot unset) ────

fn j_unset(x: u8) -> u8
    mut d: u8
    if x > 9
        d = 5
    else
        d = 6
    end
    return d - 5                     // PROVEN
end

fn j_unset_miss(x: u8) -> u8
    mut d: u8
    if x > 9
        d = 5
    else
        d = 4
    end
    return d - 5                     // KEPT
end

// ── Other operations, and a signed local ───────────────────────────────────

fn j_mul(x: u8) -> u8
    mut d: u8 = 1
    if x > 9
        d = 3
    end
    return d * 85                    // PROVEN
end

fn j_mul_miss(x: u8) -> u8
    mut d: u8 = 1
    if x > 9
        d = 4
    end
    return d * 85                    // KEPT
end

fn j_sub(x: u8) -> u8
    mut d: u8 = 1
    if x > 9
        d = 5
    end
    return d - 1                     // PROVEN
end

fn j_sub_miss(x: u8) -> u8
    mut d: u8 = 0
    if x > 9
        d = 5
    end
    return d - 1                     // KEPT
end

fn j_i8(x: u8) -> i8
    mut d: i8 = -28
    if x > 9
        d = 27
    end
    return d - 100                   // PROVEN
end

fn j_i8_miss(x: u8) -> i8
    mut d: i8 = -29
    if x > 9
        d = 27
    end
    return d - 100                   // KEPT
end

// The shape of the issue: a u32 index plus a 0-or-1 offset.
fn j_u32(i: u32) -> u32
    mut d: u32 = 0
    if (i & 63) < 63
        d = 1
    end
    const j: u32 = i & 4095
    return j + d                     // PROVEN
end

// ── What a write's value is read from ──────────────────────────────────────

// A local declared after it, before the write.
fn j_later(x: u8) -> u8
    mut d: u8 = 0
    const e: u8 = x & 55
    if x > 9
        d = e
    end
    return d + 200                   // PROVEN
end

fn j_later_miss(x: u8) -> u8
    mut d: u8 = 0
    const e: u8 = x & 56
    if x > 9
        d = e
    end
    return d + 200                   // KEPT
end

// A call's result.
fn lo7(x: u8) -> u8
    return x & 127
end

fn lo8(x: u8) -> u8
    return x & 255
end

fn j_call(x: u8) -> u8
    mut d: u8 = 0
    if x > 9
        d = lo7(x)
    end
    return d + 128                   // PROVEN
end

fn j_call_miss(x: u8) -> u8
    mut d: u8 = 0
    if x > 9
        d = lo8(x)
    end
    return d + 128                   // KEPT
end

// A `for` variable.
fn j_for(n: i64) -> i64
    mut d: i64 = 0
    for k in 0 .. 50
        if k == n
            d = k
        end
    end
    return d + 9223372036854775758   // PROVEN
end

fn j_for_miss(n: i64) -> i64
    mut d: i64 = 0
    for k in 0 .. 51
        if k == n
            d = k
        end
    end
    return d + 9223372036854775758   // KEPT
end

// ── Writes in a loop ───────────────────────────────────────────────────────

fn j_loop(x: u8, n: i64) -> u8
    mut d: u8 = 0
    for k in 0 .. n
        if (k & 1) == 0
            d = x & 55
        end
    end
    return d + 200                   // PROVEN
end

fn j_loop_miss(x: u8, n: i64) -> u8
    mut d: u8 = 0
    for k in 0 .. n
        if (k & 1) == 0
            d = x & 56
        end
    end
    return d + 200                   // KEPT
end

// Declared again on every pass.
fn j_pass(n: i64) -> u8
    mut acc: u8 = 0
    for k in 0 .. n
        mut d: u8 = 0
        if (k & 1) == 0
            d = 55
        end
        const t: u8 = d + 200        // PROVEN
        acc = wrapping(acc + t)
    end
    return acc
end

fn j_pass_miss(n: i64) -> u8
    mut acc: u8 = 0
    for k in 0 .. n
        mut d: u8 = 0
        if (k & 1) == 0
            d = 56
        end
        const t: u8 = d + 200        // KEPT
        acc = wrapping(acc + t)
    end
    return acc
end

// The step of a guarded loop: 28 + 56k stays below 256 past the guard.
fn j_step(x: u8) -> u8
    mut d: u8 = 1
    if x > 9
        d = 56
    end
    mut i: u8 = 28
    loop
        if i >= 200
            break
        end
        i = i + d                    // PROVEN
    end
    return i
end

// 28 + 57 * 3 = 199 passes the guard; 199 + 57 does not fit.
fn j_step_miss(x: u8) -> u8
    mut d: u8 = 1
    if x > 9
        d = 57
    end
    mut i: u8 = 28
    loop
        if i >= 200
            break
        end
        i = i + d                    // KEPT
    end
    return i
end

// A use above a write: the write's value is read where the write is, between
// the inner loop's guard and its step (i in 0 .. 55), and the outer loop
// carries the last one (55) to the next pass's first use.
fn j_early() -> u8
    mut d: u8 = 0
    mut acc: u8 = 0
    for r in 0 .. 2
        mut i: u8 = 0
        loop
            if i >= 56
                break
            end
            acc = d + 200            // PROVEN
            d = i
            i = i + 1
        end
    end
    return acc
end

fn j_early_miss() -> u8
    mut d: u8 = 0
    mut acc: u8 = 0
    for r in 0 .. 2
        mut i: u8 = 0
        loop
            if i >= 56
                break
            end
            acc = d + 201            // KEPT
            d = i
            i = i + 1
        end
    end
    return acc
end

// ── What withdraws the fact ────────────────────────────────────────────────

// A write that reads the local itself.
fn j_self(n: i64) -> u8
    mut d: u8 = 0
    for k in 0 .. n
        if (k & 1) == 0
            d = d + 1
        else
            d = d + 2
        end
    end
    return d + 200                   // KEPT
end

// ... or reads it through another local that reads it.
fn j_cycle(n: i64) -> u8
    mut a: u8 = 0
    mut b: u8 = 0
    for k in 0 .. n
        a = b + 1
        b = a + 1
    end
    return a + 200                   // KEPT
end

// A pointer to it.
fn j_ptr(x: u8) -> u8
    mut d: u8 = 0
    if x > 99
        d = 1
    end
    poke(&d, x)
    return d + 200                   // KEPT
end

// A closure that writes it.
fn j_closure(x: u8) -> u8
    mut d: u8 = 0
    if x > 99
        d = 1
    end
    const r: u8 = apply(x, fn(v: u8) -> u8
        d = v
        return 0
    end)
    return d + 200 + r               // KEPT
end

// A write whose value is bounded only between a guard and its loop's write:
// on the second pass of `r` the inner loop reads the d written after the
// first pass's inner loop, where i was 56.
fn j_region() -> u8
    mut d: u8 = 0
    mut acc: u8 = 0
    for r in 0 .. 2
        mut i: u8 = 0
        loop
            if i >= 56
                break
            end
            acc = d + 200            // KEPT
            i = i + 1
        end
        d = i
    end
    return acc
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    const op: i64 = arg(&arena)
    const xi: i64 = arg(&arena)
    const x: u8 = wrapping(xi)
    match op
        case 1 => println(j_if(x))
        case 2 => println(j_if_miss(x))
        case 3 => println(j_init_miss(x))
        case 4 => println(j_chain(x))
        case 5 => println(j_chain_miss(x))
        case 6 => println(j_match(x))
        case 7 => println(j_match_miss(x))
        case 8 => println(j_unset(x))
        case 9 => println(j_unset_miss(x))
        case 10 => println(j_mul(x))
        case 11 => println(j_mul_miss(x))
        case 12 => println(j_sub(x))
        case 13 => println(j_sub_miss(x))
        case 14 => println(j_i8(x))
        case 15 => println(j_i8_miss(x))
        case 16 => println(j_u32(wrapping(xi)))
        case 17 => println(j_later(x))
        case 18 => println(j_later_miss(x))
        case 19 => println(j_call(x))
        case 20 => println(j_call_miss(x))
        case 21 => println(j_for(xi))
        case 22 => println(j_for_miss(xi))
        case 23 => println(j_loop(x, 3))
        case 24 => println(j_loop_miss(x, 3))
        case 25 => println(j_pass(xi))
        case 26 => println(j_pass_miss(xi))
        case 27 => println(j_step(x))
        case 28 => println(j_step_miss(x))
        case 29 => println(j_self(xi))
        case 30 => println(j_cycle(xi))
        case 31 => println(j_ptr(x))
        case 32 => println(j_closure(x))
        case 33 => println(j_region())
        case 34 => println(j_early())
        case 35 => println(j_early_miss())
        case _ => println("no such case")
    end
end
EOF

"$BLITZC" "$SRC" "$TMP/join.c" > "$TMP/fe.log" 2>&1 || { cat "$TMP/fe.log"; fail "front end rejected the program"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/join.c" -o "$TMP/c_O0" -O0 -lm -w || fail "gcc -O0 rejected the program"
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/join.c" -o "$TMP/c_O2" -O2 -lm -w || fail "gcc -O2 rejected the program"

# ── The emitted C: a check at every KEPT line, none at a PROVEN line ─────────
kept=0; proven=0
while IFS=: read -r line text; do
    if grep -q '// KEPT' <<< "$text"; then
        grep -qF "at $SRC:$line\"" "$TMP/join.c" || fail "line $line is marked KEPT but its check was elided:$text"
        kept=$((kept + 1))
    else
        grep -qF "at $SRC:$line\"" "$TMP/join.c" && fail "line $line is marked PROVEN but still carries a check:$text"
        proven=$((proven + 1))
    fi
done < <(grep -nE '// (KEPT|PROVEN)$' "$SRC")
[ "$kept" -ge 20 ] && [ "$proven" -ge 15 ] || fail "the marked lines were not all found (kept $kept, proven $proven)"

# The line of the first `// KEPT` marker inside function <fn>.
kept_line() {
    awk -v fn="fn $1[(<]" '
        $0 ~ fn { inside = 1 }
        inside && /\/\/ KEPT$/ { print NR; exit }' "$SRC"
}

checks=0
# expect_value <op> <x> <printed>
expect_value() {
    local out rc bin
    for bin in "$TMP/c_O0" "$TMP/c_O2"; do
        out=$(printf '%s\n' "$1" "$2" | "$bin" 2>&1); rc=$?
        [ "$rc" -eq 0 ] || fail "case $1 ($2) stopped where it fits ($(basename "$bin")): $out"
        [ "$out" = "$3" ] || fail "case $1 ($2) ($(basename "$bin")): got $out, want $3"
        checks=$((checks + 1))
    done
}
# expect_abort <op> <x> <fn> <expr>
expect_abort() {
    local err rc bin want
    want="overflow: $4 at $SRC:$(kept_line "$3")"
    for bin in "$TMP/c_O0" "$TMP/c_O2"; do
        printf '%s\n' "$1" "$2" | "$bin" > "$TMP/out" 2> "$TMP/err"; rc=$?
        err=$(cat "$TMP/err")
        [ "$rc" -ne 0 ] || fail "case $1 ($2) did not stop ($(basename "$bin")); printed: $(cat "$TMP/out")"
        [ "$err" = "$want" ] || fail "case $1 ($2) ($(basename "$bin")): stderr
  got:  $err
  want: $want"
        checks=$((checks + 1))
    done
}

# One write in a branch; the initializer.
expect_value 1 10 255
expect_value 1 0 200
expect_abort 2 10 j_if_miss "d + 200"
expect_abort 3 0 j_init_miss "d + 200"
# Every arm.
expect_value 4 1 253
expect_value 4 9 255
expect_abort 5 2 j_chain_miss "d + 251"
expect_value 6 2 255
expect_abort 7 2 j_match_miss "d + 200"
# No initializer.
expect_value 8 10 0
expect_value 8 0 1
expect_abort 9 0 j_unset_miss "d - 5"
# Other operations, signed, u32.
expect_value 10 10 255
expect_abort 11 10 j_mul_miss "d * 85"
expect_value 12 0 0
expect_value 12 10 4
expect_abort 13 0 j_sub_miss "d - 1"
expect_value 14 0 -128
expect_abort 15 0 j_i8_miss "d - 100"
expect_value 16 4095 4095
expect_value 16 62 63
# What a write's value is read from.
expect_value 17 55 255
expect_abort 18 56 j_later_miss "d + 200"
expect_value 19 127 255
expect_abort 20 200 j_call_miss "d + 128"
expect_value 21 49 9223372036854775807
expect_abort 22 50 j_for_miss "d + 9223372036854775758"
# Writes in a loop.
expect_value 23 55 255
expect_abort 24 56 j_loop_miss "d + 200"
expect_value 25 3 198
expect_abort 26 1 j_pass_miss "d + 200"
expect_value 27 10 252
expect_value 27 0 200
expect_abort 28 10 j_step_miss "i + d"
# What withdraws the fact.
expect_abort 29 40 j_self "d + 200"
expect_abort 30 30 j_cycle "a + 200"
expect_abort 31 56 j_ptr "d + 200"
expect_abort 32 56 j_closure "d + 200"
expect_abort 33 0 j_region "d + 200"
# A use above a write.
expect_value 34 0 254
expect_abort 35 0 j_early_miss "d + 201"

echo "PASS api_test_overflow_join.sh ($kept kept + $proven proven sites, $checks runs)"
