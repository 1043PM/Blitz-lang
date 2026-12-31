#!/usr/bin/env bash
# A call's `require` is judged on EVERY path of the caller's body that reaches
# the call (CV_path_call): the clause, its parameters read as the call's
# operands in the state that path holds just before the call, must follow from
# the caller's requires, the branch conditions of that path and the callee's
# earlier clauses — on each path that reaches it, or the call is a runtime
# check. A call no path reaches is a runtime check too.
#
# Pinned on both sides, as api_test_contract_exits.sh pins the exits: each
# proven shape (t_*) has a runtime neighbour (f_*) that is false on a named
# input, and the second half runs every f_* row at that input, where it must
# stop, and every t_* row at the edge its proof turns on, where it must not.
#
# Shapes: a value each side of a branch writes (`mut t = 1; if a > 0 t = a end;
# need(t)`), a call under the condition that makes it true, a `match` arm's
# guard, a value read in a loop that no iteration writes, a call past an early
# return taken on another path, a write on the path that returned, a
# declaration in a nested scope that shadows the outer one, a field every path
# writes; and the rows that must stay runtime: the other side writing a bad
# value, a guard about another name, a loop-carried value, a write through the
# argument's address after the branch, a write in a closure, a write to the
# outer name before a declaration hides it, a field written on one path only,
# two pointers that may be one object.
#
# Needs the api_test shape: the subject is the verifier's verdict, which a
# `test` block never sees (the check is emitted either way).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:?usage: api_test_contract_path_sites.sh <blitzc>}"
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

cat > "$TMP/rows.blz" <<'BLZ'
struct Counter
    n: i64
end

fn need(x: i64)
    require x > 0
end

fn zero(p: *i64)
    raw(p[0]) = 0
end

fn apply(x: i64, f: fn(i64) -> i64) -> i64
    return f(x)
end

// t is a where a > 0 holds and 1 where it does not
fn t_branch(a: i64)
    mut t = 1
    if a > 0
        t = a
    end
    need(t)
end

// false at a = 0: the else side writes a
fn f_branch(a: i64)
    mut t = 1
    if a > 0
        t = a
    else
        t = a
    end
    need(t)
end

// both sides positive
fn t_both(a: i64)
    mut t = 0
    if a > 0
        t = a
    else
        t = 1 - a
    end
    need(t)
end

// false at a = 1: the else side 1 - a is 0
fn f_both(a: i64)
    mut t = 0
    if a > 1
        t = a
    else
        t = 1 - a
    end
    need(t)
end

// the condition holds where the call runs
fn t_nested(n: i64)
    if n > 0
        need(n)
    end
end

// false at n = 0
fn f_nested(n: i64)
    if n >= 0
        need(n)
    end
end

// a guard of a match arm
fn t_guard(a: i64, k: i64)
    match k
        case 0 => println(0)
        case _ if a > 0 => need(a)
        case _ => println(1)
    end
end

// false at a = 0, k = 1
fn f_guard(a: i64, k: i64)
    match k
        case 0 => println(0)
        case _ if a >= 0 => need(a)
        case _ => println(1)
    end
end

// false at a = 0, b = 1: the guard is about another name
fn f_guard_other(a: i64, b: i64, k: i64)
    match k
        case _ if b > 0 => need(a)
        case _ => println(1)
    end
end

// a value no iteration writes, read in a loop
fn t_loop(a: i64, n: i64)
    mut t = 1
    if a > 0
        t = a
    end
    for i in 0 .. n
        need(t)
    end
end

// false at n = 2: the second iteration reads the first one's write
fn f_loop_carried(n: i64)
    mut t = 1
    for i in 0 .. n
        need(t)
        t = t - 1
    end
end

// past an early return taken on another path
fn t_after_return(a: i64)
    println(a)
    if a <= 0
        return
    end
    need(a)
end

// false at a = 0
fn f_after_return(a: i64)
    println(a)
    if a < 0
        return
    end
    need(a)
end

// the write on the path that returned does not reach the call
fn t_return_write(a: i64)
    mut t = 1
    if a > 0
        t = 0
        return
    end
    need(t)
end

// false at a = 0: the write on the returning path is not this path's
fn f_return_write(a: i64)
    mut t = 0
    if a > 0
        t = 1
        return
    end
    need(t)
end

// false at any a: zero writes t through its address after the branch
fn f_pointer_write(a: i64)
    mut t = 1
    if a > 0
        t = a
    end
    zero(&t)
    need(t)
end

// false at any a: the closure writes p.n whenever apply calls it
fn f_closure(a: i64)
    mut p = Counter { n: 1 }
    if a > 0
        p.n = a
    end
    const z = apply(1, fn(m: i64) -> i64
        p.n = 0
        return m
    end)
    println(z)
    need(p.n)
end

// a declaration in a nested scope shadows the outer one there only
fn t_shadow(a: i64)
    const x: i64 = 5
    if a > 0
        const x: i64 = a
        need(x)
    end
    need(x)
end

// false at a = 1: the inner x is a - 1
fn f_shadow(a: i64)
    const x: i64 = 5
    if a > 0
        const x: i64 = a - 1
        need(x)
    end
    need(x)
end

// false at c = true: the outer x is written before a declaration hides it
fn f_shadow_write(c: bool)
    mut x: i64 = 5
    if c
        x = 0
        const x: i64 = 5
        println(x)
    end
    need(x)
end

// a field every path writes
fn t_field(p: *Counter, a: i64)
    p.n = 1
    if a > 0
        p.n = a
    end
    need(p.n)
end

// false at a = 0, p.n = 0: one path writes the field
fn f_field(p: *Counter, a: i64)
    if a > 0
        p.n = a
    end
    need(p.n)
end

// false at p == q, a = 1: q.n may be p.n
fn f_alias(p: *Counter, q: *Counter, a: i64)
    p.n = 1
    if a > 0
        q.n = 0
    end
    need(p.n)
end

BLZ
{ cat "$TMP/rows.blz"; printf 'fn main()\nend\n'; } > "$TMP/verify.blz"
OUT=$("$BLITZC" verify verify.blz 2>&1) || fail "verify.blz must verify: $OUT"
proven() { has "$OUT" "C001: Proven: require x > 0 of 'need' at $1 in '$2' [symbolic]"; }
runtime() { has "$OUT" "C002: Runtime check: require x > 0 of 'need' at $1 in '$2'"; }
for f in t_branch t_both t_loop t_return_write; do proven "need(t)" "$f"; done
proven "need(n)" t_nested
for f in t_guard t_after_return; do proven "need(a)" "$f"; done
proven "need(x)" t_shadow
proven "need(p.n)" t_field
for f in f_branch f_both f_loop_carried f_return_write f_pointer_write; do runtime "need(t)" "$f"; done
runtime "need(n)" f_nested
for f in f_guard f_guard_other f_after_return; do runtime "need(a)" "$f"; done
for f in f_closure f_field f_alias; do runtime "need(p.n)" "$f"; done
runtime "need(x)" f_shadow
proven "need(x)" f_shadow
runtime "need(x)" f_shadow_write
# t_shadow's two calls are both proven: no runtime row names it.
if grep -qF "C002: Runtime check: require x > 0 of 'need' at need(x) in 't_shadow'" <<< "$OUT"; then
    fail "both calls of t_shadow must be proven: $OUT"
fi

# Every runtime row above is false at its named input, and no proven row is:
# each f_* row stops there, each t_* row runs at the edge its proof turns on.
{ cat "$TMP/rows.blz"; cat <<'BLZ'
test "f_branch at a = 0" stops "precondition: x > 0 (0 > 0)"
    f_branch(0)
end

test "f_both at a = 1" stops "precondition: x > 0 (0 > 0)"
    f_both(1)
end

test "f_nested at n = 0" stops "precondition: x > 0 (0 > 0)"
    f_nested(0)
end

test "f_guard at a = 0" stops "precondition: x > 0 (0 > 0)"
    f_guard(0, 1)
end

test "f_guard_other at a = 0, b = 1" stops "precondition: x > 0 (0 > 0)"
    f_guard_other(0, 1, 5)
end

test "f_loop_carried at n = 2" stops "precondition: x > 0 (0 > 0)"
    f_loop_carried(2)
end

test "f_after_return at a = 0" stops "precondition: x > 0 (0 > 0)"
    f_after_return(0)
end

test "f_return_write at a = 0" stops "precondition: x > 0 (0 > 0)"
    f_return_write(0)
end

test "f_pointer_write" stops "precondition: x > 0 (0 > 0)"
    f_pointer_write(3)
end

test "f_closure" stops "precondition: x > 0 (0 > 0)"
    f_closure(3)
end

test "f_shadow at a = 1" stops "precondition: x > 0 (0 > 0)"
    f_shadow(1)
end

test "f_shadow_write at c = true" stops "precondition: x > 0 (0 > 0)"
    f_shadow_write(true)
end

test "f_field at a = 0" stops "precondition: x > 0 (0 > 0)"
    mut c = Counter { n: 0 }
    f_field(&c, 0)
end

test "f_alias at p == q" stops "precondition: x > 0 (0 > 0)"
    mut c = Counter { n: 0 }
    f_alias(&c, &c, 1)
end

test "every proven row at its edge"
    mut c = Counter { n: 0 }
    t_branch(0 - 3)
    t_branch(4)
    t_both(0)
    t_both(0 - 2)
    t_both(3)
    t_nested(0)
    t_nested(2)
    t_guard(0 - 1, 1)
    t_guard(2, 1)
    t_loop(0 - 1, 3)
    t_after_return(0)
    t_after_return(1)
    t_return_write(0)
    t_return_write(1)
    t_shadow(0 - 2)
    t_shadow(1)
    t_field(&c, 0 - 1)
    t_field(&c, 2)
end
BLZ
} > "$TMP/run.blz"
RUN=$("$REPO/blitz.sh" test run.blz 2>&1) || fail "every row must behave at its input: $RUN"
has "$RUN" "test result: ok. 15 passed; 0 failed"

echo "PASS: api_test_contract_path_sites"
exit 0
