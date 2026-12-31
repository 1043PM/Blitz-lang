#!/usr/bin/env bash
# A callee's `ensure` is a fact about its call where the path runs on past it
# (CV_path_return): `result` is a symbol of the call's own, each parameter the
# operand as the callee's return leaves it (an `old()` the operand before the
# call), and a place reached through a pointer a symbol of its value at the
# return, read from the statement after the call until something may write it.
# Codegen checks every ensure at every return it applies to whatever the
# verifier proved, so a proven ensure and a runtime-checked one are facts
# alike, and a false one stops the program at the callee before any later
# check; a vacuous ensure states nothing about the call and is not assumed.
#
# The grid: a proven, a runtime-checked true and a runtime-checked false
# callee ensure; old(param) and a parameter the callee writes; a field written
# through a pointer parameter (read in the next statement, after another
# write, before and after the call in its own statement, after a later ensure
# that may write it, through a pointer the callee rebinds, at the caller's
# exit with and without a `defer` between); a call nested in an expression,
# stored then overwritten, assigned, on one branch, in a condition, in the
# right side of `and` / `or`, in a loop; recursive and mutually recursive
# callees; a closure parameter's literals; a generic callee; a callee in
# another file; a `Result` through `?` and `??`; a struct result; a pipeline;
# a chain whose `map` calls a callee with an ensure, and a filter answering by
# a call; a vacuous ensure. The certificate must reach the verify verdicts.
#
# Pinned both ways: every proven row is listed, each with a runtime neighbour
# that stops at a named input; the false callee ensure stops at the callee,
# before the caller's check; and every proven row runs at the edge its proof
# turns on.
#
# Needs the api_test shape: the subject is the verifier's verdict, which a
# `test` block never sees (the check is emitted either way).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:?usage: api_test_contract_callee_ensures.sh <blitzc>}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"
export BLITZ_HOME="$REPO"
unset BLITZ_VERIFY_STRICT
fail() { echo "FAIL: $*"; exit 1; }
has() { grep -qxF -- "$2" <<< "$1" || fail "missing: $2
--- output ---
$1"; }

cat > "$TMP/lib.blz" <<'BLZ'
// a callee in another file
pub fn lclamp(x: i64) -> i64
    ensure result > 0
    if x < 1 return 1 end
    return x
end
BLZ

cat > "$TMP/rows.blz" <<'BLZ'
import "lib.blz"

struct Counter
    n: i64
end

struct Pair
    a: i64
    b: i64
end

fn need(n: i64) -> i64
    require n > 0
    return n
end

fn need6(n: i64) -> i64
    require n > 5
    return n
end

fn need2(a: i64, b: i64) -> i64
    require a > 0
    require b > 0
    return a + b
end

// --- callees

// proven
fn clamp(x: i64) -> i64
    ensure result > 0
    if x < 1 return 1 end
    return x
end

// checked at run time, and true
fn sq1(x: i64) -> i64
    ensure result > 0
    return x * x + 1
end

// checked at run time, and false at x = 0
fn sq(x: i64) -> i64
    ensure result > 0
    return x * x
end

// old(param)
fn inc(x: i64) -> i64
    ensure result == old(x) + 1
    return x + 1
end

// writes the parameter its ensure reads: the ensure is not about the operand
fn wpar(x: i64) -> i64
    ensure result == x
    x = x + 1
    return x
end

// a field the call writes through a pointer parameter
fn bump(c: *Counter)
    ensure c.n > old(c.n)
    ensure c.n > 0
    if c.n < 0
        c.n = 1
    else
        c.n = c.n + 1
    end
end

fn set1(c: *Counter) -> i64
    ensure c.n >= 1
    c.n = 1
    return 1
end

fn zap(c: *Counter)
    c.n = 0
end

fn zapb(c: *Counter) -> bool
    c.n = 0
    return true
end

// a later ensure may write the field the first one read
fn set1z(c: *Counter, d: *Counter) -> i64
    ensure c.n >= 1
    ensure zapb(d)
    c.n = 1
    return 1
end

// rebinds the pointer its ensure reads through
fn rebind(c: *Counter, d: *Counter)
    ensure c.n >= 1
    c = d
    c.n = 1
end

// recursive
fn sum(n: i64) -> i64
    require n >= 0
    ensure result >= 0
    if n == 0 return 0 end
    return sum(n - 1) + n
end

fn dec(n: i64) -> i64
    ensure result >= 0
    if n <= 0 return 0 end
    return dec(n - 1) - 1
end

// mutually recursive
fn ping(n: i64) -> i64
    require n >= 0
    ensure result >= 0
    if n == 0 return 0 end
    return pong(n - 1) + 1
end

fn pong(n: i64) -> i64
    require n >= 0
    ensure result >= 0
    if n == 0 return 0 end
    return ping(n - 1) + 2
end

fn pa(n: i64) -> i64
    ensure result > 0
    if n <= 0 return 1 end
    return pb(n - 1) - 1
end

fn pb(n: i64) -> i64
    ensure result > 0
    if n <= 0 return 1 end
    return pa(n - 1)
end

// closure parameters
fn apply(x: i64, f: fn(i64) -> i64) -> i64
    const r = f(x)
    return need(r)
end

fn apply2(x: i64, f: fn(i64) -> i64) -> i64
    const r = f(x)
    return need(r)
end

// generic
generic fn gid<T>(x: T) -> T
    ensure result == x
    return x
end

generic fn glen<T>(v: *Vec<T>) -> i64
    ensure result >= 0
    return v.length
end

enum Failure
    Small
end

// a Result
fn rpos(x: i64) -> Result<i64>
    ensure result > 0
    if x < 1 return Error(Failure.Small, "small") end
    return Ok(x)
end

// a struct result
fn mk(x: i64) -> Pair
    ensure result.a > 0
    if x < 1 return Pair { a: 1, b: x } end
    return Pair { a: x, b: x }
end

// --- callers

fn c_proven(x: i64) -> i64
    const n = clamp(x)
    return need(n)
end

fn c_proven_f(x: i64) -> i64
    const n = clamp(x) - 2
    return need(n)
end

fn c_rt(x: i64) -> i64
    return need(sq1(x))
end

fn c_rt_f(x: i64) -> i64
    return need(sq1(x) - 1)
end

fn c_false(x: i64) -> i64
    return need(sq(x))
end

fn c_old(x: i64) -> i64
    return need(inc(x) - x)
end

fn c_old_f(x: i64) -> i64
    return need(inc(x) - x - 1)
end

fn c_wpar(x: i64) -> i64
    return need(x - wpar(x) + 1)
end

fn c_place(k: i64) -> i64
    mut c = Counter { n: k }
    bump(&c)
    return need(c.n)
end

fn c_place_p(c: *Counter) -> i64
    bump(c)
    return need(c.n)
end

fn c_place_p_f(c: *Counter) -> i64
    bump(c)
    return need6(c.n)
end

fn c_place_zap(k: i64) -> i64
    mut c = Counter { n: k }
    bump(&c)
    zap(&c)
    return need(c.n)
end

fn c_place_pre(c: *Counter) -> i64
    if c.n > 5
        set1(c)
        return need6(c.n)
    end
    return 0
end

fn c_place_before(c: *Counter) -> i64
    set1(c)
    return need2(c.n, set1(c))
end

fn c_place_after(c: *Counter) -> i64
    return need2(set1(c), c.n)
end

fn c_place_after_f(c: *Counter) -> i64
    return need2(set1(c), c.n - 1)
end

fn c_place_later(c: *Counter, d: *Counter) -> i64
    set1z(c, d)
    return need(c.n)
end

fn c_place_rebind(p: *Counter, q: *Counter) -> i64
    rebind(p, q)
    return need(p.n)
end

fn c_place_exit(c: *Counter) -> i64
    ensure c.n >= 1
    set1(c)
    return 0
end

fn c_place_defer(c: *Counter) -> i64
    ensure c.n >= 1
    defer zap(c)
    set1(c)
    return 0
end

fn c_nested(x: i64) -> i64
    return need(clamp(x) + 1)
end

fn c_nested_f(x: i64) -> i64
    return need(clamp(x) - 1)
end

fn c_over(x: i64) -> i64
    mut n = clamp(x)
    n = n - 5
    return need(n)
end

fn c_assign(x: i64) -> i64
    mut n = 0
    n = clamp(x)
    return need(n)
end

fn c_branch(x: i64, c: i64) -> i64
    mut n = 1
    if c > 0
        n = clamp(x)
    end
    return need(n)
end

fn c_branch_f(x: i64, c: i64) -> i64
    mut n = 0
    if c > 0
        n = clamp(x)
    end
    return need(n)
end

fn c_cond(x: i64) -> i64
    if inc(x) > 5
        return need6(x + 1)
    end
    return 0
end

fn c_cond_f(x: i64) -> i64
    if inc(x) > 5
        return need6(x)
    end
    return 0
end

fn c_and(x: i64, c: bool) -> i64
    if c and inc(x) > 5
        return need6(x + 1)
    end
    return 0
end

fn c_or(x: i64, c: bool) -> i64
    if c or inc(x) > 5
        return need6(x + 1)
    end
    return 0
end

fn c_or_f(x: i64, c: bool) -> i64
    if c or inc(x) <= 5
        return 0
    end
    return need6(x + 1)
end

fn c_loop(k: i64) -> i64
    mut s = 0
    for i in 0 .. k
        const n = clamp(i - 1)
        s = s + need(n)
    end
    return s
end

fn c_loop_f(k: i64) -> i64
    mut acc = 0
    for i in 0 .. k
        acc = clamp(i)
    end
    return need(acc)
end

fn c_rec(n: i64) -> i64
    return need(sum(n) + 1)
end

fn c_rec_f(n: i64) -> i64
    return need(sum(n))
end

fn c_mut(n: i64) -> i64
    return need(ping(n) + 1)
end

fn c_mut_f(n: i64) -> i64
    return need(ping(n))
end

fn c_clo(x: i64) -> i64
    return apply(x, fn(v: i64) -> i64
        ensure result > 0
        if v < 1 return 1 end
        return v
    end) + apply(x, fn(v: i64) -> i64
        ensure result >= 1
        return 7
    end)
end

fn c_clo_f(x: i64) -> i64
    return apply2(x, fn(v: i64) -> i64
        ensure result > 0
        return 3
    end) + apply2(x, fn(v: i64) -> i64
        ensure result >= 0
        if v < 0 return 0 end
        return 2
    end)
end

fn c_gen(x: i64) -> i64
    return need(gid<i64>(x))
end

fn c_glen(v: *Vec<i64>) -> i64
    return need(glen(v) + 1)
end

fn c_glen_f(v: *Vec<i64>) -> i64
    return need(glen(v))
end

fn c_lib(x: i64) -> i64
    const n = lclamp(x)
    return need(n)
end

fn c_lib_f(x: i64) -> i64
    return need(lclamp(x) - 1)
end

fn c_res(x: i64) -> Result<i64>
    const n = rpos(x)?
    return Ok(need(n))
end

fn c_res_f(x: i64) -> i64
    const n = rpos(x) ?? 0
    return need(n)
end

fn c_struct(x: i64) -> i64
    const p = mk(x)
    return need(p.a)
end

fn c_struct_f(x: i64) -> i64
    const p = mk(x)
    return need(p.b)
end

fn c_chain(v: Vec<i64>) -> i64
    return v.iter().map(clamp).filter(fn(y: i64) -> bool
        require y > 0
        return true
    end).count()
end

fn c_chain_f(v: Vec<i64>) -> i64
    return v.iter().map(fn(x: i64) -> i64
        return clamp(x) - 1
    end).filter(fn(y: i64) -> bool
        require y > 0
        return true
    end).count()
end

fn ispos(x: i64) -> bool
    ensure result == true
    return true
end

fn c_chain_pred(v: Vec<i64>) -> i64
    return v.iter().filter(ispos).filter(fn(y: i64) -> bool
        require y > 0
        return true
    end).count()
end

fn c_field(x: i64) -> i64
    return need(mk(x).a)
end

fn c_field_f(x: i64) -> i64
    return need(mk(x).b)
end

// a pipeline: the piped value fills the slot recorded for it
fn add(a: i64, b: i64) -> i64
    ensure result == a + b
    return a + b
end

fn c_pipe(x: i64) -> i64
    const n = clamp(x) |> add(1)
    return need(n - 1)
end

fn c_pipe_f(x: i64) -> i64
    const n = clamp(x) |> add(0 - 1)
    return need(n)
end
BLZ
{ cat "$TMP/rows.blz"; printf 'fn main()\nend\n'; } > "$TMP/verify.blz"
OUT=$("$BLITZC" verify verify.blz 2>&1) || fail "verify.blz must verify: $OUT"
# a proven callee ensure, its false neighbour a runtime check
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(n) in 'c_proven' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(n) in 'c_proven_f'"
# an ensure checked at run time, true, and false: assumed alike, the false one stops at the callee
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(sq1(x)) in 'c_rt' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(sq1(x) - 1) in 'c_rt_f'"
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(sq(x)) in 'c_false' [symbolic]"
# old(param), and a parameter the callee writes, which is not the operand at its return
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(inc(x) - x) in 'c_old' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(inc(x) - x - 1) in 'c_old_f'"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(x - wpar(x) + 1) in 'c_wpar'"
# a field the call writes through a pointer: its value at the return, ended by the next write
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(c.n) in 'c_place' [symbolic]"
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(c.n) in 'c_place_p' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 5 of 'need6' at need6(c.n) in 'c_place_p_f'"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(c.n) in 'c_place_zap'"
has "$OUT" "C002: Runtime check: require n > 5 of 'need6' at need6(c.n) in 'c_place_pre'"
# a read before the call in its statement, and one after it
has "$OUT" "C001: Proven: require a > 0 of 'need2' at need2(c.n, set1(c)) in 'c_place_before' [symbolic]"
has "$OUT" "C002: Runtime check: require b > 0 of 'need2' at need2(c.n, set1(c)) in 'c_place_before'"
has "$OUT" "C002: Runtime check: require a > 0 of 'need2' at need2(set1(c), c.n) in 'c_place_after'"
has "$OUT" "C001: Proven: require b > 0 of 'need2' at need2(set1(c), c.n) in 'c_place_after' [symbolic]"
has "$OUT" "C002: Runtime check: require a > 0 of 'need2' at need2(set1(c), c.n - 1) in 'c_place_after_f'"
has "$OUT" "C002: Runtime check: require b > 0 of 'need2' at need2(set1(c), c.n - 1) in 'c_place_after_f'"
# a later ensure that may write the place, and a callee that rebinds the pointer
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(c.n) in 'c_place_later'"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(p.n) in 'c_place_rebind'"
# the caller's own ensure at its exit, and with a defer between the call and the exit
has "$OUT" "C001: Proven: ensure c.n >= 1 in 'c_place_exit' [symbolic]"
has "$OUT" "C002: Runtime check: ensure c.n >= 1 in 'c_place_defer'"
# a call nested in an expression
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(clamp(x) + 1) in 'c_nested' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(clamp(x) - 1) in 'c_nested_f'"
# stored and overwritten, assigned, on one branch only
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(n) in 'c_over'"
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(n) in 'c_assign' [symbolic]"
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(n) in 'c_branch' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(n) in 'c_branch_f'"
# a call in a condition; in the right side of `and` / `or`, a fact only where it ran
has "$OUT" "C001: Proven: require n > 5 of 'need6' at need6(x + 1) in 'c_cond' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 5 of 'need6' at need6(x) in 'c_cond_f'"
has "$OUT" "C001: Proven: require n > 5 of 'need6' at need6(x + 1) in 'c_and' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 5 of 'need6' at need6(x + 1) in 'c_or'"
has "$OUT" "C001: Proven: require n > 5 of 'need6' at need6(x + 1) in 'c_or_f' [symbolic]"
# in a loop
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(n) in 'c_loop' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(acc) in 'c_loop_f'"
# recursive and mutually recursive callees: assumed at the recursive call, their own ensures proven
has "$OUT" "C001: Proven: ensure result >= 0 in 'sum' [symbolic]"
has "$OUT" "C002: Runtime check: ensure result >= 0 in 'dec'"
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(sum(n) + 1) in 'c_rec' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(sum(n)) in 'c_rec_f'"
has "$OUT" "C001: Proven: ensure result >= 0 in 'ping' [symbolic]"
has "$OUT" "C001: Proven: ensure result >= 0 in 'pong' [symbolic]"
has "$OUT" "C001: Proven: ensure result > 0 in 'pb' [symbolic]"
has "$OUT" "C002: Runtime check: ensure result > 0 in 'pa'"
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(ping(n) + 1) in 'c_mut' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(ping(n)) in 'c_mut_f'"
# a closure parameter: what every bound literal ensures
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(r) in 'apply' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(r) in 'apply2'"
# a generic callee: a clause over a value of a type parameter is no fact, one over an i64 is
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(gid<i64>(x)) in 'c_gen'"
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(glen(v) + 1) in 'c_glen' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(glen(v)) in 'c_glen_f'"
# a callee in another file
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(n) in 'c_lib' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(lclamp(x) - 1) in 'c_lib_f'"
# a Result: a fact through `?` only
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(n) in 'c_res' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(n) in 'c_res_f'"
# a struct result
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(p.a) in 'c_struct' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(p.b) in 'c_struct_f'"
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(mk(x).a) in 'c_field' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(mk(x).b) in 'c_field_f'"
# a pipeline
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(n - 1) in 'c_pipe' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(n) in 'c_pipe_f'"
# a chain whose map calls a callee with an ensure; a filter answering by a call still gives nothing
has "$OUT" "C001: Proven: require y > 0 of 'the closure passed to .filter' at v.iter().map(clamp).filter(fn(y: i64) -> bool … end) in 'c_chain' [symbolic]"
has "$OUT" "C002: Runtime check: require y > 0 of 'the closure passed to .filter' at v.iter().map(fn(x: i64) -> i64 … end).filter(fn(y: i64) -> bool … end) in 'c_chain_f'"
has "$OUT" "C002: Runtime check: require y > 0 of 'the closure passed to .filter' at v.iter().filter(ispos).filter(fn(y: i64) -> bool … end) in 'c_chain_pred'"
if grep -qF "E_CONTRACT_VACUOUS" <<< "$OUT"; then
    fail "no clause of the grid is vacuous: $OUT"
fi
# The certificate reaches the same verdicts: no part of them depends on what
# the command ran before the verifier.
CERT=$("$BLITZC" cert verify.blz) || fail "blz cert failed: $CERT"
VP=$(grep -c "^C001: Proven: require" <<< "$OUT")
CP=$(jq '[.call_sites[] | select(.status == "proven" and ((.file // "") | startswith("std/") | not))] | length' <<< "$CERT")
[ "$VP" = "$CP" ] || fail "verify proves $VP call sites, the certificate $CP"
VE=$(grep -c "^C001: Proven: ensure" <<< "$OUT")
CE=$(jq '[.contracts[] | select(.clause == "ensure" and .status == "proven" and ((.file // "") | startswith("std/") | not))] | length' <<< "$CERT")
[ "$VE" = "$CE" ] || fail "verify proves $VE ensures, the certificate $CE"

# A vacuous ensure is no fact at its call; the same clause, not vacuous, is.
cat > "$TMP/vac.blz" <<'BLZ'
fn need(n: i64) -> i64
    require n > 0
    return n
end

// a vacuous ensure: it states nothing about the call, so it is no fact there;
// the same clause, not vacuous, is
fn vac(x: i64) -> i64
    require x > 0
    ensure x > 0
    return 0
end

fn nvac(x: i64) -> i64
    ensure x > 0
    return 0
end

fn c_vac(y: i64) -> i64
    const t = vac(y)
    return need(y)
end

fn c_nvac(y: i64) -> i64
    const t = nvac(y)
    return need(y)
end

fn main()
end
BLZ
VOUT=$("$BLITZC" verify vac.blz 2>&1)
has "$VOUT" "C002: Runtime check: require n > 0 of 'need' at need(y) in 'c_vac'"
has "$VOUT" "C001: Proven: require n > 0 of 'need' at need(y) in 'c_nvac' [symbolic]"
grep -qF "E_CONTRACT_VACUOUS: ensure x > 0 in 'vac'" <<< "$VOUT" || fail "vac's ensure must be vacuous: $VOUT"

# Every runtime neighbour stops at its named input, the false callee ensure at
# the callee; every proven row runs at its edge.
{ cat "$TMP/rows.blz"; sed -n '/^\/\/ a vacuous/,$p' "$TMP/vac.blz" | sed '/^fn main()/,$d'; cat <<'BLZ'

test "c_proven_f at x = -3" stops "precondition: n > 0 (-1 > 0)"
    c_proven_f(0 - 3)
end

test "c_rt_f at x = 0" stops "precondition: n > 0 (0 > 0)"
    c_rt_f(0)
end

test "c_false at x = 0 stops at the callee's ensure" stops "postcondition: result > 0 (0 > 0)"
    c_false(0)
end

test "c_old_f at x = 4" stops "precondition: n > 0 (0 > 0)"
    c_old_f(4)
end

test "c_wpar at x = 3" stops "precondition: n > 0 (0 > 0)"
    c_wpar(3)
end

test "c_place_zap at k = 5" stops "precondition: n > 0 (0 > 0)"
    c_place_zap(5)
end

test "c_place_p_f at c.n = 0" stops "precondition: n > 5 (1 > 5)"
    mut c = Counter { n: 0 }
    c_place_p_f(&c)
end

test "c_place_pre at c.n = 9" stops "precondition: n > 5 (1 > 5)"
    mut c = Counter { n: 9 }
    c_place_pre(&c)
end

test "c_place_after_f at c.n = 0" stops "precondition: b > 0 (0 > 0)"
    mut c = Counter { n: 0 }
    c_place_after_f(&c)
end

test "c_place_later at c == d" stops "precondition: n > 0 (0 > 0)"
    mut c = Counter { n: 0 }
    c_place_later(&c, &c)
end

test "c_place_rebind at p != q" stops "precondition: n > 0 (0 > 0)"
    mut p = Counter { n: 0 }
    mut q = Counter { n: 0 }
    c_place_rebind(&p, &q)
end

test "c_place_defer at c.n = 0" stops "postcondition: c.n >= 1 (0 >= 1)"
    mut c = Counter { n: 0 }
    c_place_defer(&c)
end

test "c_nested_f at x = -3" stops "precondition: n > 0 (0 > 0)"
    c_nested_f(0 - 3)
end

test "c_over at x = 3" stops "precondition: n > 0 (-2 > 0)"
    c_over(3)
end

test "c_branch_f at c = 0" stops "precondition: n > 0 (0 > 0)"
    c_branch_f(5, 0)
end

test "c_cond_f at x = 5" stops "precondition: n > 5 (5 > 5)"
    c_cond_f(5)
end

test "c_or at c = true" stops "precondition: n > 5 (1 > 5)"
    c_or(0, true)
end

test "c_loop_f at k = 0" stops "precondition: n > 0 (0 > 0)"
    c_loop_f(0)
end

test "dec at n = 1" stops "postcondition: result >= 0 (-1 >= 0)"
    dec(1)
end

test "c_rec_f at n = 0" stops "precondition: n > 0 (0 > 0)"
    c_rec_f(0)
end

test "pa at n = 1" stops "postcondition: result > 0 (0 > 0)"
    pa(1)
end

test "c_mut_f at n = 0" stops "precondition: n > 0 (0 > 0)"
    c_mut_f(0)
end

test "apply2 through its second literal at x = -1" stops "precondition: n > 0 (0 > 0)"
    c_clo_f(0 - 1)
end

test "c_gen at x = 0" stops "precondition: n > 0 (0 > 0)"
    c_gen(0)
end

test "c_glen_f on an empty Vec" stops "precondition: n > 0 (0 > 0)"
    mut v: Vec<i64> = Vec.new(ambient, 2)
    c_glen_f(&v)
end

test "c_lib_f at x = 0" stops "precondition: n > 0 (0 > 0)"
    c_lib_f(0)
end

test "c_res_f at x = 0" stops "precondition: n > 0 (0 > 0)"
    c_res_f(0)
end

test "c_struct_f at x = 0" stops "precondition: n > 0 (0 > 0)"
    c_struct_f(0)
end

test "c_field_f at x = 0" stops "precondition: n > 0 (0 > 0)"
    c_field_f(0)
end

test "c_pipe_f at x = 0" stops "precondition: n > 0 (0 > 0)"
    c_pipe_f(0)
end

test "c_chain_f on [0]" stops "precondition: y > 0 (0 > 0)"
    mut v: Vec<i64> = Vec.new(ambient, 2)
    v.push(0)
    c_chain_f(v)
end

test "c_chain_pred on [0]" stops "precondition: y > 0 (0 > 0)"
    mut v: Vec<i64> = Vec.new(ambient, 2)
    v.push(0)
    c_chain_pred(v)
end

test "c_nvac at y = 0 stops at the callee's ensure" stops "postcondition: x > 0 (0 > 0)"
    c_nvac(0)
end

test "every proven row at its edge"
    mut c = Counter { n: 0 - 5 }
    mut d = Counter { n: 0 }
    mut v: Vec<i64> = Vec.new(ambient, 2)
    v.push(0 - 4)
    assertEq(c_proven(0 - 3), 1)?
    assertEq(c_rt(0), 1)?
    assertEq(c_old(0 - 5), 1)?
    assertEq(c_place(0 - 5), 1)?
    assertEq(c_place_p(&c), 1)?
    assertEq(c_place_before(&d), 2)?
    assertEq(c_place_after(&d), 2)?
    assertEq(c_place_exit(&d), 0)?
    assertEq(c_nested(0 - 3), 2)?
    assertEq(c_assign(0 - 3), 1)?
    assertEq(c_branch(0 - 3, 1), 1)?
    assertEq(c_cond(5), 6)?
    assertEq(c_and(5, true), 6)?
    assertEq(c_or_f(5, false), 6)?
    assertEq(c_loop(2), 2)?
    assertEq(c_rec(0), 1)?
    assertEq(c_mut(0), 1)?
    assertEq(c_clo(0 - 2), 8)?
    assertEq(c_glen(&v), 2)?
    assertEq(c_lib(0 - 3), 1)?
    assertEq(c_res(1)?, 1)?
    assertEq(c_struct(0 - 1), 1)?
    assertEq(c_field(0 - 1), 1)?
    assertEq(c_pipe(0 - 3), 1)?
    assertEq(c_chain(v), 1)?
    assertEq(c_vac(1), 1)?
end
BLZ
} > "$TMP/run.blz"
RUN=$("$REPO/blitz.sh" test run.blz 2>&1) || fail "every row must behave at its input: $RUN"
has "$RUN" "test result: ok. 34 passed; 0 failed"

# The guards that keep a call's ensures off the paths where it did not
# return. `chk` ensures its operand positive and checks nothing else, so each
# row below is proven only if the guard is gone; t_ran, where the call did
# run, is the control that the fact reaches need at all. Each guarded row
# fails on the compiler with its guard removed (CV_path_return's `if maybe`
# made `if false`: g_and, g_or; CV_path_run's right side of `and`/`or` run
# with the outer `maybe` alone: g_and, g_or; DeferStmt dropped from its
# `after`: g_defer; the closure literals' common facts replaced by the last
# literal's: g_clo).
cat > "$TMP/guards.blz" <<'BLZ'
fn need(n: i64) -> i64
    require n > 0
    return n
end

fn chk(x: i64) -> bool
    ensure x > 0
    return true
end

fn apply3(x: i64, f: fn(i64) -> i64) -> i64
    const r = f(x)
    return need(r)
end

fn t_ran(x: i64) -> i64
    const r = chk(x)
    return need(x)
end

fn g_and(x: i64, k: i64) -> i64
    if k > 0 and chk(x)
        return 0
    end
    return need(x)
end

fn g_or(x: i64, k: i64) -> i64
    const b = k > 0 or chk(x)
    return need(x)
end

fn g_defer(x: i64) -> i64
    defer chk(x)
    return need(x)
end

// the literal with the ensure last: the facts kept are those both give
fn g_clo(x: i64) -> i64
    return apply3(x, fn(v: i64) -> i64
        return v - 100
    end) + apply3(x, fn(v: i64) -> i64
        ensure result > 0
        if v < 1 return 1 end
        return v
    end)
end

test "g_and at k = 0, x = -3" stops "precondition: n > 0 (-3 > 0)"
    const r = g_and(0 - 3, 0)
end

test "g_or at k = 1, x = -3" stops "precondition: n > 0 (-3 > 0)"
    const r = g_or(0 - 3, 1)
end

test "g_defer at x = -3" stops "precondition: n > 0 (-3 > 0)"
    const r = g_defer(0 - 3)
end

test "g_clo at x = 5" stops "precondition: n > 0 (-95 > 0)"
    const r = g_clo(5)
end

test "t_ran at x = 2"
    assertEq(t_ran(2), 2)?
end
BLZ
KOUT=$("$BLITZC" verify guards.blz 2>&1)
has "$KOUT" "C001: Proven: require n > 0 of 'need' at need(x) in 't_ran' [symbolic]"
has "$KOUT" "C002: Runtime check: require n > 0 of 'need' at need(x) in 'g_and'"
has "$KOUT" "C002: Runtime check: require n > 0 of 'need' at need(x) in 'g_or'"
has "$KOUT" "C002: Runtime check: require n > 0 of 'need' at need(x) in 'g_defer'"
has "$KOUT" "C002: Runtime check: require n > 0 of 'need' at need(r) in 'apply3'"
KRUN=$("$REPO/blitz.sh" test guards.blz 2>&1) || fail "the guard rows must behave at their inputs: $KRUN"
has "$KRUN" "test result: ok. 5 passed; 0 failed"

# A call in a generic body whose receiver is typed by a type parameter names
# one declaration per instance (ASTNode_callees_at): a fact holds where it
# returned only if every one of them ensures it. An ensure over an operand
# that is no value of a type parameter reaches the template: `x.chk(v)` runs
# A_chk, which ensures nothing, in one<A> and B_chk, which ensures v > 0, in
# one<B> — no fact, and one<A> at v = -3 stops at need; `x.pos(v)` ensures
# v > 0 in both instances — proven. one fails on the compiler that keeps the
# last declaration's facts instead of the common ones (CV_return_facts).
# A fact about the call's value does not reach the template yet
# (DEBT(cv-template-call-value)): use<T>'s `x.get()` is a runtime check
# whatever its declarations ensure.
cat > "$TMP/gen.blz" <<'BLZ'
struct A
    n: i64
end

struct B
    n: i64
end

fn need(n: i64) -> i64
    require n > 0
    return n
end

fn A_chk(a: *A, v: i64) -> bool
    return true
end

fn B_chk(b: *B, v: i64) -> bool
    ensure v > 0
    return true
end

fn A_pos(a: *A, v: i64) -> bool
    ensure v > 0
    return true
end

fn B_pos(b: *B, v: i64) -> bool
    ensure v > 0
    return true
end

fn A_get(a: *A) -> i64
    ensure result > 0
    return 1
end

fn B_get(b: *B) -> i64
    ensure result > 0
    return 2
end

generic fn one<T>(x: *T, v: i64) -> i64
    const ok = x.chk(v)
    return need(v)
end

generic fn both<T>(x: *T, v: i64) -> i64
    const ok = x.pos(v)
    return need(v)
end

generic fn use<T>(x: *T) -> i64
    return need(x.get())
end

test "one<A> at v = -3" stops "precondition: n > 0 (-3 > 0)"
    mut a = A { n: 1 }
    const r = one<A>(&a, 0 - 3)
end

test "one<B>, both and use at their edges"
    mut a = A { n: 1 }
    mut b = B { n: 0 }
    assertEq(one<B>(&b, 1), 1)?
    assertEq(both<A>(&a, 1), 1)?
    assertEq(both<B>(&b, 1), 1)?
    assertEq(use<A>(&a), 1)?
    assertEq(use<B>(&b), 2)?
end
BLZ
GOUT=$("$BLITZC" verify gen.blz 2>&1)
has "$GOUT" "C002: Runtime check: require n > 0 of 'need' at need(v) in 'one'"
has "$GOUT" "C001: Proven: require n > 0 of 'need' at need(v) in 'both' [symbolic]"
has "$GOUT" "C002: Runtime check: require n > 0 of 'need' at need(x.get()) in 'use'"
GRUN=$("$REPO/blitz.sh" test gen.blz 2>&1) || fail "the generic receiver rows must behave at their inputs: $GRUN"
has "$GRUN" "test result: ok. 2 passed; 0 failed"

# --- A place's value before the first call that may write it is its value at
# entry (SubstMap.fresh), so an `old()` of the callee's relates to the caller's.
# Each way that value may be gone by then has a row, run where its clause is false.
cat > places.blz <<'BLZ'
struct C
    n: i64
end

struct Seen
    c: *C
end

fn Seen_toString(self: *Seen, arena: *Arena) -> string
    self.c.n = self.c.n + 40
    return "seen"
end

fn inc(c: *C)
    ensure c.n == old(c.n) + 1
    c.n = c.n + 1
end

fn wipe(c: *C)
    c.n = 0
end

fn wiping(c: *C) -> bool
    c.n = 0
    return true
end

fn setp(p: *i64, v: i64)
    raw(p[0]) = v
end

enum Failure
    Any
end

fn may(c: *C, k: i64) -> Result<i64>
    ensure c.n == old(c.n) + 1
    if k == 0
        c.n = 0
        return Error(Failure.Any, "no")
    end
    c.n = c.n + 1
    return Ok(k)
end

fn t_first(c: *C)
    ensure c.n > old(c.n)
    inc(c)
end

fn t_twice(c: *C)
    ensure c.n == old(c.n) + 2
    inc(c)
    inc(c)
end

fn t_before(c: *C) -> i64
    ensure result == old(c.n)
    const was: i64 = c.n
    inc(c)
    return was
end

fn t_try(c: *C, k: i64) -> Result<i64>
    ensure c.n == old(c.n) + 1
    may(c, k)?
    return Ok(c.n)
end

fn t_branch(c: *C, b: bool)
    ensure c.n >= old(c.n)
    if b inc(c) end
end

fn t_required(c: *C)
    require c.n > 5
    ensure c.n > 6
    inc(c)
end

fn f_off(c: *C)
    ensure c.n > old(c.n) + 1
    inc(c)
end

fn f_after_call(c: *C)
    ensure c.n > old(c.n)
    wipe(c)
    inc(c)
end

fn f_after_alias(c: *C, q: *C)
    ensure c.n > old(c.n)
    q.n = 0
    inc(c)
end

fn f_after_pointer(c: *C, p: *i64)
    ensure c.n > old(c.n)
    raw(p[0]) = 0
    inc(c)
end

fn f_after_text(c: *C, s: Seen) allocs
    ensure c.n == old(c.n) + 1
    print(f"{s} ")
    inc(c)
end

fn f_loop(c: *C, k: i64)
    ensure c.n <= old(c.n) + 1
    for i in 0 .. k
        inc(c)
    end
end

fn f_other(c: *C, q: *C)
    ensure c.n == old(c.n)
    inc(q)
end

fn f_deferred(c: *C)
    ensure c.n > old(c.n)
    defer wipe(c)
    inc(c)
end

fn f_untried(c: *C, k: i64) -> i64
    ensure c.n > old(c.n)
    return may(c, k) ?? 0
end

fn f_clause(c: *C)
    require wiping(c)
    ensure c.n > old(c.n) + 1
    inc(c)
end

fn f_read_after(c: *C) -> i64
    ensure result == old(c.n)
    inc(c)
    return c.n
end

fn main()
    const k: string = (Stdin.readLine(ambient, 40) ?? "").trim(ambient)
    mut c: C = C { n: 6 }
    if k.eq("t_first") t_first(&c) end
    if k.eq("t_twice") t_twice(&c) end
    if k.eq("t_before") println(t_before(&c)) end
    if k.eq("t_try") println(t_try(&c, 1) ?? 0) end
    if k.eq("t_branch") t_branch(&c, true) end
    if k.eq("t_required") t_required(&c) end
    if k.eq("f_off") f_off(&c) end
    if k.eq("f_after_call") f_after_call(&c) end
    if k.eq("f_after_alias") f_after_alias(&c, &c) end
    if k.eq("f_after_pointer") f_after_pointer(&c, &c.n) end
    if k.eq("f_after_text") f_after_text(&c, Seen { c: &c }) end
    if k.eq("f_loop") f_loop(&c, 3) end
    if k.eq("f_other") f_other(&c, &c) end
    if k.eq("f_deferred") f_deferred(&c) end
    if k.eq("f_untried") println(f_untried(&c, 0)) end
    if k.eq("f_clause") f_clause(&c) end
    if k.eq("f_read_after") println(f_read_after(&c)) end
    setp(&c.n, 0)
end
BLZ
POUT=$("$BLITZC" verify places.blz 2>&1) || fail "places.blz must verify: $POUT"
"$BLITZC" run places.blz places.c > places.out 2>&1 || fail "places.blz must compile: $(cat places.out)"
source "$REPO/tools/cflags.sh"
gcc $BLZ_CSEM -I "$REPO/lib" places.c -o places -w -lm || fail "places.blz must link"
for f in t_first t_twice t_before t_try t_branch t_required; do
    grep -q "^C001: .* in '$f' \[" <<< "$POUT" || fail "$f must be proven: $POUT"
    ./places > /dev/null 2>&1 <<< "$f" || fail "$f must run"
done
for f in f_off f_after_call f_after_alias f_after_pointer f_after_text f_loop f_other f_deferred f_untried f_clause f_read_after; do
    grep -q "^C002: .*ensure .* in '$f'" <<< "$POUT" || fail "$f must stay a runtime check: $POUT"
    PRUN=$(./places 2>&1 <<< "$f") && fail "$f must stop, and ran: $PRUN"
    grep -q "postcondition: .* — $f at" <<< "$PRUN" || fail "$f must stop at its ensure: $PRUN"
done

echo "PASS: api_test_contract_callee_ensures"
exit 0
