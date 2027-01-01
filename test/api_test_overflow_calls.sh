#!/usr/bin/env bash
# The range pass's facts across a call (src/ovf_calls.blz) and its guards
# (src/ovf_range.blz): a call's result in its callee's summary, a parameter in
# the hull of its arguments, a `require`/`ensure` clause, a self-recursive
# function read as a loop, a guard written `not (…)` or counting down. An
# elided check that was needed is a silent wrong answer, so every cell of the
# grid — loop shape × operation × fact source — is a pair: a case whose check
# must be left out (`// PROVEN`), and a near miss one step past it whose check
# must stay (`// KEPT`) and stop the program at that line when driven there.
# The near misses include each way a caller can escape the count: a call from
# a closure body, from a `require` clause, from a generic body through a
# receiver whose type is a type parameter, and from inside a call cycle. A
# call's result also lies in what its callee's own walk says, with the
# parameter facts its callers give it (OvfCalls_record_ctx): the callers are
# proven again from that, callees first, so a chain of calls narrows end to end.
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

SRC="$TMP/calls.blz"
cat > "$SRC" <<'EOF'
fn arg(arena: *Arena) -> i64
    const line: string = Stdin.readLine(arena, 64) ?? "0"
    return line.trim(arena).toInt() ?? 0
end

fn apply(x: u8, body: fn(u8) -> u8) -> u8
    return body(x)
end

// ── A call's result: its callee's return hull ──────────────────────────────

fn lo7(x: u8) -> u8
    return x & 127
end

fn c_sum(x: u8) -> u8
    return lo7(x) + 128              // PROVEN
end

fn lo8(x: u8) -> u8
    return x & 255
end

fn c_sum_miss(x: u8) -> u8
    return lo8(x) + 128              // KEPT
end

fn pick(b: bool) -> u8
    if b
        return 7
    end
    return 9
end

fn c_pick(x: u8) -> u8
    return pick(x > 9) + 246         // PROVEN
end

fn c_pick_miss(x: u8) -> u8
    return pick(x > 9) + 247         // KEPT
end

// ── A call's result: its callee's `ensure` ─────────────────────────────────

fn capped(x: u8) -> u8
    ensure result <= 100
    if x > 100
        return 100
    end
    return x
end

fn c_ensure(x: u8) -> u8
    return capped(x) + 155           // PROVEN
end

fn capped_miss(x: u8) -> u8
    ensure result <= 101
    if x > 101
        return 101
    end
    return x
end

fn c_ensure_miss(x: u8) -> u8
    return capped_miss(x) + 155      // KEPT
end

// The promise is false: the program stops at the `ensure`, never past it.
fn liar(x: u8) -> u8
    ensure result <= 100
    return x
end

fn c_liar(x: u8) -> u8
    return liar(x) + 155             // PROVEN
end

// ── A parameter: the hull of every call's arguments ────────────────────────

fn p_add(k: u8) -> u8
    return k + 200                   // PROVEN
end

fn c_param(x: u8) -> u8
    const a: u8 = p_add(x & 31)
    return wrapping(a + p_add(x & 55))
end

fn p_add_miss(k: u8) -> u8
    return k + 200                   // KEPT
end

fn c_param_miss(x: u8) -> u8
    const a: u8 = p_add_miss(x & 31)
    return wrapping(a + p_add_miss(x & 56))
end

// A call from a closure body is added with no facts about its arguments.
fn p_closure(k: u8) -> u8
    return k + 200                   // KEPT
end

fn c_closure(x: u8) -> u8
    const a: u8 = p_closure(x & 31)
    return wrapping(a + apply(x, p_closure))
end

// A call in a `require` is counted but never walked: the fact is withdrawn.
fn p_in_require(k: u8) -> u8
    return k + 200                   // KEPT
end

fn c_in_require(x: u8) -> u8
    require p_in_require(x) >= 200
    return p_in_require(x & 31)
end

// A receiver typed by a type parameter names its callee only per instance.
fn bump8_u8(k: u8) -> u8
    return k + 200                   // KEPT
end

generic fn via<T>(x: T) -> T
    return x.bump8()
end

fn c_generic(x: u8) -> u8
    const a: u8 = bump8_u8(x & 31)
    return wrapping(a + via<u8>(x))
end

fn bump9_u8(k: u8) -> u8
    return k + 200                   // PROVEN
end

fn c_generic_twin(x: u8) -> u8
    return bump9_u8(x & 31)
end

// A chain: each callee's parameter carries its caller's argument.
fn ch_c(n: u8) -> u8
    return n + 192                   // PROVEN
end

fn ch_b(m: u8) -> u8
    return ch_c(m + 1)               // PROVEN
end

fn ch_a(k: u8) -> u8
    return ch_b(k * 2)               // PROVEN
end

fn c_chain(x: u8) -> u8
    return ch_a(x & 31)
end

fn ch2_c(n: u8) -> u8
    return n + 192                   // KEPT
end

fn ch2_b(m: u8) -> u8
    return ch2_c(m + 1)              // PROVEN
end

fn ch2_a(k: u8) -> u8
    return ch2_b(k * 2)              // PROVEN
end

fn c_chain_miss(x: u8) -> u8
    return ch2_a(x & 63)
end

// A call cycle: each one's caller inside the cycle comes after it.
fn m_even(j: u8, k: u8) -> u8
    if j == 0
        return k + 200               // KEPT
    end
    return m_odd(j - 1, k)
end

fn m_odd(j: u8, k: u8) -> u8
    if j == 0
        return k
    end
    return m_even(j - 1, k)
end

// ── A parameter: its `require` ─────────────────────────────────────────────

fn r_add(k: u8) -> u8
    require k < 56
    return k + 200                   // PROVEN
end

fn r_add_miss(k: u8) -> u8
    require k < 57
    return k + 200                   // KEPT
end

// ── Loops whose variable reaches a call ────────────────────────────────────

fn f_mul(k: u32) -> u32
    return k * 16777216              // PROVEN
end

fn c_loop_up() -> u32
    mut acc: u32 = 0
    mut i: u32 = 0
    loop
        if i >= 256
            break
        end
        acc = wrapping(acc + f_mul(i))
        i = i + 1                    // PROVEN
    end
    return acc
end

fn f_mul_miss(k: u32) -> u32
    return k * 16777216              // KEPT
end

fn c_loop_up_miss() -> u32
    mut acc: u32 = 0
    mut i: u32 = 0
    loop
        if i >= 257
            break
        end
        acc = wrapping(acc + f_mul_miss(i))
        i = i + 1                    // PROVEN
    end
    return acc
end

fn f_mul_not(k: u32) -> u32
    return k * 16777216              // PROVEN
end

fn c_loop_not() -> u32
    mut acc: u32 = 0
    mut i: u32 = 0
    loop
        if not (i < 256)
            break
        end
        acc = wrapping(acc + f_mul_not(i))
        i = i + 1                    // PROVEN
    end
    return acc
end

fn f_mul_not_miss(k: u32) -> u32
    return k * 16777216              // KEPT
end

fn c_loop_not_miss() -> u32
    mut acc: u32 = 0
    mut i: u32 = 0
    loop
        if not (i < 257)
            break
        end
        acc = wrapping(acc + f_mul_not_miss(i))
        i = i + 1                    // PROVEN
    end
    return acc
end

// A guard read from input bounds nothing.
fn c_loop_n(n: u8) -> u8
    mut s: u8 = 0
    mut i: u8 = 0
    loop
        if not (i < n)
            break
        end
        s = wrapping(s + i)
        i = i + 1                    // PROVEN
    end
    return s
end

// ── Loops that count down ──────────────────────────────────────────────────

fn c_down() -> u8
    mut s: u8 = 0
    mut i: u8 = 200
    loop
        if i == 0
            break
        end
        const t: u8 = i + 55         // PROVEN
        s = wrapping(s + t)
        i = i - 1                    // PROVEN
    end
    return s
end

fn c_down_miss() -> u8
    mut s: u8 = 0
    mut i: u8 = 200
    loop
        if i == 0
            break
        end
        const t: u8 = i + 56         // KEPT
        s = wrapping(s + t)
        i = i - 1                    // PROVEN
    end
    return s
end

fn c_down_ne() -> u8
    mut s: u8 = 0
    mut i: u8 = 200
    loop
        if not (i != 0)
            break
        end
        const t: u8 = i + 55         // PROVEN
        s = wrapping(s + t)
        i = i - 1                    // PROVEN
    end
    return s
end

fn c_down_step() -> u8
    mut s: u8 = 0
    mut i: u8 = 201
    loop
        if i <= 1
            break
        end
        const t: u8 = i + 54         // PROVEN
        s = wrapping(s + t)
        i = i - 2                    // PROVEN
    end
    return s
end

fn c_down_step_miss() -> u8
    mut s: u8 = 0
    mut i: u8 = 201
    loop
        if i <= 1
            break
        end
        const t: u8 = i + 55         // KEPT
        s = wrapping(s + t)
        i = i - 2                    // PROVEN
    end
    return s
end

// A counter whose step is a call's result.
fn two(x: u8) -> u8
    return x & 2
end

fn c_loop_sum(x: u8) -> u8
    mut k: u8 = 0
    for i in 0 .. 127
        k = k + two(x)               // PROVEN
    end
    return k
end

fn c_loop_sum_miss(x: u8) -> u8
    mut k: u8 = 0
    for i in 0 .. 128
        k = k + two(x)               // KEPT
    end
    return k
end

// ── Self recursion read as a loop ──────────────────────────────────────────

fn r_sum(j: u8, s: u8) -> u8
    if j == 0
        return s
    end
    return r_sum(j - 1, s + 3)       // PROVEN
end

fn r_sum_miss(j: u8, s: u8) -> u8
    if j == 0
        return s
    end
    return r_sum_miss(j - 1, s + 3)  // KEPT
end

fn r_sum_input(j: u8, s: u8) -> u8
    if j == 0
        return s
    end
    return r_sum_input(j - 1, s + 3) // KEPT
end

fn r_tree(d: u8, s: u8) -> u8
    if d == 0
        return s
    end
    const a: u8 = r_tree(d - 1, s + 1)   // PROVEN
    const b: u8 = r_tree(d - 1, s + 1)   // PROVEN
    return wrapping(a + b)
end

fn r_tree_miss(d: u8, s: u8) -> u8
    if d == 0
        return s
    end
    const a: u8 = r_tree_miss(d - 1, s + 1)  // KEPT
    const b: u8 = r_tree_miss(d - 1, s + 1)  // KEPT
    return wrapping(a + b)
end

// The guard need not come first: what runs before it cannot change `j`.
fn r_late(j: u8, s: u8) -> u8
    const odd: bool = (s & 1) == 1
    if j == 0
        if odd
            return s
        end
        return s
    end
    return r_late(j - 1, s + 3)      // PROVEN
end

fn r_up(j: u8, s: u8) -> u8
    if j >= 85
        return s
    end
    return r_up(j + 1, s + 3)        // PROVEN
end

fn r_up_miss(j: u8, s: u8) -> u8
    if j >= 86
        return s
    end
    return r_up_miss(j + 1, s + 3)   // KEPT
end

// One self-call that is no counter's step makes `s` no counter.
fn r_mixed(j: u8, s: u8) -> u8
    if j == 0
        return s
    end
    if j == 200
        return r_mixed(j - 1, s * 2) // KEPT
    end
    return r_mixed(j - 1, s + 3)     // KEPT
end

// A parameter every self-call passes on unchanged keeps its entry hull.
fn r_inv(j: u8, k: u8) -> u8
    if j == 0
        return k + 200               // PROVEN
    end
    return r_inv(j - 1, k)
end

fn r_inv_miss(j: u8, k: u8) -> u8
    if j == 0
        return k + 200               // KEPT
    end
    return r_inv_miss(j - 1, k)
end

// ── A call's result: its callee's walk with its parameter facts ───────────

fn s_inc(x: u8) -> u8
    return x + 1
end

fn c_s_inc(x: u8) -> u8
    return s_inc(x & 7) + 247        // PROVEN
end

fn s_inc_miss(x: u8) -> u8
    return x + 1
end

fn c_s_inc_miss(x: u8) -> u8
    return s_inc_miss(x & 15) + 247  // KEPT
end

// Two levels: the leaf's summary narrows the middle's, which narrows here.
fn s_leaf(z: u8) -> u8
    return z + 1
end

fn s_mid(y: u8) -> u8
    return s_leaf(y) * 2
end

fn c_s_chain(x: u8) -> u8
    return s_mid(x & 3) + 247        // PROVEN
end

fn s_leaf_miss(z: u8) -> u8
    return z + 1
end

fn s_mid_miss(y: u8) -> u8
    return s_leaf_miss(y) * 2
end

fn c_s_chain_miss(x: u8) -> u8
    return s_mid_miss(x & 7) + 247   // KEPT
end

// Its `ensure` meets what its walk says: the walk bounds it above (15), the
// `ensure` below (5); `* 17` needs the first and `- 85` the second.
fn s_floor(x: u8) -> u8
    ensure result >= 5
    if x < 5
        return 5
    end
    return x
end

fn c_s_floor(x: u8) -> u8
    return s_floor(x & 15) * 17 - 85 // PROVEN
end

// A call from a closure body adds no fact about its argument, so the summary
// its result is read with holds no bound from the other call's mask.
fn s_closure(x: u8) -> u8
    return x + 1
end

fn c_s_closure(x: u8) -> u8
    const a: u8 = s_closure(x & 7)
    const b: u8 = apply(x, fn(v: u8) -> u8 return s_closure(v) + 247 end) // KEPT
    return a ^ b
end

// A function in a call cycle takes no parameter fact.
fn s_ping(j: u8, k: u8) -> u8
    if j == 0
        return k + 1
    end
    return s_pong(j - 1, k)
end

fn s_pong(j: u8, k: u8) -> u8
    if j == 0
        return k + 1
    end
    return s_ping(j - 1, k)
end

fn c_s_cycle(x: u8) -> u8
    return s_ping(2, x & 7) + 248    // KEPT
end

// A self-recursive function: its invariant parameter's hull bounds its result.
fn s_rec(j: u8, k: u8) -> u8
    if j == 0
        return k
    end
    return s_rec(j - 1, k)
end

fn c_s_rec(x: u8) -> u8
    return s_rec(5, x & 55) + 200    // PROVEN
end

fn s_rec_miss(j: u8, k: u8) -> u8
    if j == 0
        return k
    end
    return s_rec_miss(j - 1, k)
end

fn c_s_rec_miss(x: u8) -> u8
    return s_rec_miss(5, x & 56) + 200 // KEPT
end

// A `return` of another function's call hands back that call's result.
fn s_big(x: u8) -> u8
    return x
end

fn s_fwd(x: u8) -> u8
    if x > 7
        return s_big(x)
    end
    return 0
end

fn c_s_fwd(x: u8) -> u8
    return s_fwd(x & 15) + 248       // KEPT
end

// A parameter a self-call passes on changed is no invariant: no hull fact.
fn s_cnt(j: u8, k: u8) -> u8
    if j == 0
        return k
    end
    return s_cnt(j - 1, k + 1)
end

fn c_s_cnt(x: u8) -> u8
    return s_cnt(5, x & 55) + 200    // KEPT
end

// ── An argument that is a call: its callee's narrowed result ──────────────

fn a_inner(x: u8) -> u8
    return x + 1
end

fn a_outer(y: u8) -> u8
    return y + 247                   // PROVEN
end

fn c_a_nest(x: u8) -> u8
    return a_outer(a_inner(x & 7))
end

fn a_inner_miss(x: u8) -> u8
    return x + 1
end

fn a_outer_miss(y: u8) -> u8
    return y + 247                   // KEPT
end

fn c_a_nest_miss(x: u8) -> u8
    return a_outer_miss(a_inner_miss(x & 15))
end

// Two sites: the fact is rebuilt from both, so the wide one keeps the check.
fn a2_inner(x: u8) -> u8
    return x + 1
end

fn a2_outer(y: u8) -> u8
    return y + 247                   // KEPT
end

fn c_a2(x: u8) -> u8
    const a: u8 = a2_outer(a2_inner(x & 7))
    return a ^ a2_outer(x & 15)
end

// Three levels: each round carries the bound one call further.
fn a3_c(x: u8) -> u8
    return x * 2
end

fn a3_b(x: u8) -> u8
    return x + 1
end

fn a3_a(y: u8) -> u8
    return y + 238                   // PROVEN
end

fn c_a3(x: u8) -> u8
    return a3_a(a3_b(a3_c(x & 7)))
end

// A value that depends on itself through a call: the rounds end, and the
// check stays where the value can leave its type.
fn a_dec(s: u8) -> u8
    return s - 1                     // KEPT
end

fn c_a_cycle(n: i64) -> u8
    mut x: u8 = 7
    for k in 0 .. n
        x = a_dec(x)
    end
    return x
end

fn three(v: i64) -> i64
    return 3
end

// A call through a closure parameter calls what it is handed, whatever
// top-level function shares its name: no summary answers for it.
fn k_via(three: fn(i64) -> i64, m: i64) -> i64
    return three(m) * 2      // KEPT
end

fn k_param_named_like_fn(m: i64) -> i64
    return k_via(fn(v: i64) -> i64
        return v
    end, m)
end

// A local of another block named like a function is no binding of the
// call's callee (ASTNode.binding_id): the call is the function's, summary and all.
fn k_local_named_like_fn(m: i64) -> i64
    mut r: i64 = 0
    if m > 0
        const three: i64 = m
        r = three
    end
    const t: i64 = three(m) * 2      // PROVEN
    return r + t
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    const op: i64 = arg(&arena)
    const xi: i64 = arg(&arena)
    const x: u8 = wrapping(xi)
    match op
        case 1 => println(c_sum(x))
        case 2 => println(c_sum_miss(x))
        case 3 => println(c_pick(x))
        case 4 => println(c_pick_miss(x))
        case 5 => println(c_ensure(x))
        case 6 => println(c_ensure_miss(x))
        case 7 => println(c_liar(x))
        case 8 => println(c_param(x))
        case 9 => println(c_param_miss(x))
        case 10 => println(c_closure(x))
        case 11 => println(c_in_require(x))
        case 12 => println(c_generic(x))
        case 13 => println(c_generic_twin(x))
        case 14 => println(c_chain(x))
        case 15 => println(c_chain_miss(x))
        case 16 => println(m_even(4, x & 31))
        case 17 => println(r_add(x))
        case 18 => println(r_add_miss(x))
        case 19 => println(c_loop_up())
        case 20 => println(c_loop_up_miss())
        case 21 => println(c_loop_not())
        case 22 => println(c_loop_not_miss())
        case 23 => println(c_loop_n(x))
        case 24 => println(c_down())
        case 25 => println(c_down_miss())
        case 26 => println(c_down_ne())
        case 27 => println(c_down_step())
        case 28 => println(c_down_step_miss())
        case 29 => println(c_loop_sum(x))
        case 30 => println(c_loop_sum_miss(x))
        case 31 => println(r_sum(85, 0))
        case 32 => println(r_sum_miss(86, 0))
        case 33 => println(r_sum_input(x, 0))
        case 34 => println(r_tree(10, 245))
        case 35 => println(r_tree_miss(10, 246))
        case 36 => println(r_late(85, 0))
        case 37 => println(r_up(0, 0))
        case 38 => println(r_up_miss(0, 0))
        case 39 => println(r_mixed(86, 0))
        case 40 => println(r_inv(5, x & 55))
        case 41 => println(r_inv_miss(5, x & 56))
        case 42 => println(m_odd(3, x & 31))
        case 43 => println(c_s_inc(x))
        case 44 => println(c_s_inc_miss(x))
        case 45 => println(c_s_chain(x))
        case 46 => println(c_s_chain_miss(x))
        case 47 => println(c_s_floor(x))
        case 48 => println(c_s_closure(x))
        case 49 => println(c_s_cycle(x))
        case 50 => println(c_s_rec(x))
        case 51 => println(c_s_rec_miss(x))
        case 52 => println(c_s_fwd(x))
        case 53 => println(c_s_cnt(x))
        case 54 => println(c_a_nest(x))
        case 55 => println(c_a_nest_miss(x))
        case 56 => println(c_a3(x))
        case 57 => println(c_a_cycle(xi))
        case 58 => println(c_a2(x))
        case 59 => println(k_param_named_like_fn(xi))
        case 60 => println(k_local_named_like_fn(xi))
        case _ => println("no such case")
    end
end
EOF

"$BLITZC" "$SRC" "$TMP/calls.c" > "$TMP/fe.log" 2>&1 || { cat "$TMP/fe.log"; fail "front end rejected the program"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/calls.c" -o "$TMP/c_O0" -O0 -lm -w || fail "gcc -O0 rejected the program"
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/calls.c" -o "$TMP/c_O2" -O2 -lm -w || fail "gcc -O2 rejected the program"

# ── The emitted C: a check at every KEPT line, none at a PROVEN line ─────────
kept=0; proven=0
while IFS=: read -r line text; do
    if grep -q '// KEPT' <<< "$text"; then
        grep -qF "at $SRC:$line\"" "$TMP/calls.c" || fail "line $line is marked KEPT but its check was elided:$text"
        kept=$((kept + 1))
    else
        grep -qF "at $SRC:$line\"" "$TMP/calls.c" && fail "line $line is marked PROVEN but still carries a check:$text"
        proven=$((proven + 1))
    fi
done < <(grep -nE '// (KEPT|PROVEN)$' "$SRC")
[ "$kept" -ge 34 ] && [ "$proven" -ge 41 ] || fail "the marked lines were not all found (kept $kept, proven $proven)"

# The line of the <n>th (default first) `// KEPT` marker inside function <fn>.
kept_line() {
    awk -v fn="fn $1[(<]" -v want="${2:-1}" '
        $0 ~ fn { inside = 1 }
        inside && /\/\/ KEPT$/ { seen++; if (seen == want) { print NR; exit } }' "$SRC"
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
# expect_abort <op> <x> <fn> <expr> [<nth KEPT marker in fn>]
expect_abort() {
    local err rc bin want
    want="overflow: $4 at $SRC:$(kept_line "$3" "${5:-1}")"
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
# expect_stop <op> <x> <text>: the program stops with a report holding <text>.
expect_stop() {
    local rc bin
    for bin in "$TMP/c_O0" "$TMP/c_O2"; do
        printf '%s\n' "$1" "$2" | "$bin" > "$TMP/out" 2> "$TMP/err"; rc=$?
        [ "$rc" -ne 0 ] || fail "case $1 ($2) did not stop ($(basename "$bin")); printed: $(cat "$TMP/out")"
        grep -qF "$3" "$TMP/err" || fail "case $1 ($2) ($(basename "$bin")): stderr has no '$3': $(cat "$TMP/err")"
        grep -q '^overflow' "$TMP/err" && fail "case $1 ($2) ($(basename "$bin")): stopped on an overflow, not on '$3'"
        checks=$((checks + 1))
    done
}

# A call's result.
expect_value 1 255 255
expect_abort 2 200 c_sum_miss "lo8(x) + 128"
expect_value 3 10 253
expect_value 3 0 255
expect_abort 4 0 c_pick_miss "pick(x > 9) + 247"
expect_value 5 250 255
expect_abort 6 250 c_ensure_miss "capped_miss(x) + 155"
expect_value 7 50 205
expect_stop 7 200 "postcondition"
# A parameter.
expect_value 8 55 222
expect_abort 9 56 p_add_miss "k + 200"
expect_abort 10 100 p_closure "k + 200"
expect_abort 11 100 p_in_require "k + 200"
expect_abort 12 100 bump8_u8 "k + 200"
expect_value 13 255 231
expect_value 14 31 255
expect_abort 15 63 ch2_c "n + 192"
expect_value 16 31 231
expect_value 42 31 231
expect_value 17 55 255
expect_stop 17 60 "precondition"
expect_abort 18 56 r_add_miss "k + 200"
# Loops whose variable reaches a call.
expect_value 19 0 2147483648
expect_abort 20 0 f_mul_miss "k * 16777216"
expect_value 21 0 2147483648
expect_abort 22 0 f_mul_not_miss "k * 16777216"
expect_value 23 255 129
# Loops that count down.
expect_value 24 0 124
expect_abort 25 0 c_down_miss "i + 56"
expect_value 26 0 124
expect_value 27 0 240
expect_abort 28 0 c_down_step_miss "i + 55"
expect_value 29 2 254
expect_abort 30 2 c_loop_sum_miss "k + two(x)"
# Self recursion.
expect_value 31 0 255
expect_abort 32 0 r_sum_miss "s + 3"
expect_value 33 85 255
expect_abort 33 86 r_sum_input "s + 3"
expect_value 34 0 0
expect_abort 35 0 r_tree_miss "s + 1"
expect_value 36 0 255
expect_value 37 0 255
expect_abort 38 0 r_up_miss "s + 3"
expect_abort 39 0 r_mixed "s + 3" 2
expect_value 40 55 255
expect_abort 41 56 r_inv_miss "k + 200"
# A call's result: its callee's walk with its parameter facts.
expect_value 43 7 255
expect_abort 44 15 c_s_inc_miss "s_inc_miss(x & 15) + 247"
expect_value 45 3 255
expect_abort 46 7 c_s_chain_miss "s_mid_miss(x & 7) + 247"
expect_value 47 15 170
expect_value 47 0 0
expect_abort 48 15 c_s_closure "s_closure(v) + 247"
expect_abort 49 7 c_s_cycle "s_ping(2, x & 7) + 248"
expect_value 50 55 255
expect_abort 51 56 c_s_rec_miss "s_rec_miss(5, x & 56) + 200"
expect_value 52 7 248
expect_abort 52 8 c_s_fwd "s_fwd(x & 15) + 248"
expect_abort 53 55 c_s_cnt "s_cnt(5, x & 55) + 200"
# An argument that is a call.
expect_value 54 7 255
expect_abort 55 15 a_outer_miss "y + 247"
expect_value 56 7 253
expect_value 57 7 0
expect_abort 57 8 a_dec "s - 1"
expect_abort 58 15 a2_outer "y + 247"
expect_value 59 5 10
expect_abort 59 9223372036854775807 k_via "three(m) * 2"
expect_value 60 5 11

echo "PASS api_test_overflow_calls.sh ($kept kept + $proven proven sites, $checks runs)"
