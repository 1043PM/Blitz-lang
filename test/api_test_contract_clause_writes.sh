#!/usr/bin/env bash
# A contract's clauses are code the program runs in order, so a clause that
# calls may write what a later clause reads. Every place that turns one clause
# into a fact for another reads the writes as the body walk does
# (CV_walk_unmodeled_writes, the alias model of src/cv_alias.blz):
#   - at a call site (CV_judge_rows), a clause name an earlier clause may have
#     written is no longer the call's operand (CV_site_name), so the clause is
#     a runtime check; every other clause keeps its proof;
#   - in the declaration, a require is a fact where the body starts, and so for
#     its `old()` reads and its calls, only when no LATER clause may write what
#     it reads (CV_sibling_verdicts answers what is left), for a function and a
#     machine event alike.
#
# The grid: five write forms (`&x` handed to a writing call, the same write
# one call further down, a call whose leaf is declared `@writes(dst)`, a field
# written through the address of a by-value struct, a field written through a
# pointer parameter, and through another pointer that may be the same object)
# × three clause orders (the write between two reads, `a_*`; the write first,
# `b_*`; the write last, `w_*`) × whether the clause read after the write reads
# the written place (it becomes a runtime check) or another one (it stays
# proven). Then the same write with a branch at the caller, in a closure
# literal's clauses, and before an ensure that reads the written parameter.
#
# Pinned both ways: every proven row is listed, and the second half runs each
# runtime row whose clause is false at a named input, where it must stop, and
# the proven ones at their edge, where they must not. Each runtime row of the
# by-value forms was proven before this rule (#839); the pointer-parameter
# rows were already runtime at the call, whose caller declines a field reached
# through a pointer it hands over, and are pinned so a sharper caller model
# cannot make them proven.
#
# Needs the api_test shape: the subject is the verifier's verdict, which a
# `test` block never sees (the check is emitted either way).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:?usage: api_test_contract_clause_writes.sh <blitzc>}"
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

struct Box
    m: i64
end

// zeroes what p points at
fn zero_it(p: *i64) -> bool
    raw(p[0]) = 0
    return true
end

// the same write, one call further down
fn zero2(p: *i64) -> bool
    return zero_it(p)
end

// writes through dst by Memcpy, whose leaf is declared @writes(dst)
fn put0(dst: *u8) -> bool
    mut z: u8 = 0
    Memcpy(dst, &z, 1)
    return true
end

// writes a field through its pointer parameter
fn bump0(c: *Counter) -> bool
    c.n = 0
    return true
end

fn set9(p: *i64) -> bool
    raw(p[0]) = 9
    return true
end

// --- the write between two reads of the place it writes, then a read of
// another place

fn a_amp(x: i64, y: i64) -> i64
    require x > 3
    require zero_it(&x)
    require x > 3
    require y > 3
    return 0
end

fn a_deep(x: i64, y: i64) -> i64
    require x > 3
    require zero2(&x)
    require x > 3
    require y > 3
    return 0
end

fn a_eff(b: u8, y: i64) -> i64
    require b > 3
    require put0(&b)
    require b > 3
    require y > 3
    return 0
end

fn a_val(s: Counter, y: i64) -> i64
    require s.n > 3
    require bump0(&s)
    require s.n > 3
    require y > 3
    return 0
end

fn a_fld(p: *Counter, y: i64) -> i64
    require p.n > 3
    require bump0(p)
    require p.n > 3
    require y > 3
    return 0
end

fn a_alias(p: *Counter, q: *Counter, y: i64) -> i64
    require p.n > 3
    require bump0(q)
    require p.n > 3
    require y > 3
    return 0
end

// q may be any Counter but never the callee's own copy s
fn a_other(s: Counter, q: *Counter, y: i64) -> i64
    require y > 3
    require bump0(q)
    require s.n > 3
    return 0
end

// --- the write in the first clause, read in the second

fn b_amp(x: i64, y: i64) -> i64
    require zero_it(&x)
    require x > 3
    require y > 3
    return 0
end

fn b_deep(x: i64, y: i64) -> i64
    require zero2(&x)
    require x > 3
    require y > 3
    return 0
end

fn b_eff(b: u8, y: i64) -> i64
    require put0(&b)
    require b > 3
    require y > 3
    return 0
end

fn b_val(s: Counter, y: i64) -> i64
    require bump0(&s)
    require s.n > 3
    require y > 3
    return 0
end

fn b_fld(p: *Counter, y: i64) -> i64
    require bump0(p)
    require p.n > 3
    require y > 3
    return 0
end

fn b_alias(p: *Counter, q: *Counter, y: i64) -> i64
    require bump0(q)
    require p.n > 3
    require y > 3
    return 0
end

// --- the write after every read

fn w_amp(x: i64, y: i64) -> i64
    require x > 3
    require y > 3
    require zero_it(&x)
    return 0
end

fn w_val(s: Counter, y: i64) -> i64
    require s.n > 3
    require y > 3
    require bump0(&s)
    return 0
end

// --- the callers: every clause that reads a place no earlier clause wrote
// follows from their requires

fn c_amp(x: i64, y: i64) -> i64
    require x > 3
    require y > 3
    return a_amp(x, y) + a_deep(x, y) + b_amp(x, y) + b_deep(x, y) + w_amp(x, y)
end

fn c_eff(b: u8, y: i64) -> i64
    require b > 3
    require y > 3
    return a_eff(b, y) + b_eff(b, y)
end

fn c_val(s: Counter, q: *Counter, y: i64) -> i64
    require s.n > 3
    require y > 3
    return a_val(s, y) + b_val(s, y) + w_val(s, y) + a_other(s, q, y)
end

fn c_ptr(p: *Counter, q: *Counter, y: i64) -> i64
    require p.n > 3
    require y > 3
    return a_fld(p, y) + a_alias(p, q, y) + b_fld(p, y) + b_alias(p, q, y)
end

// --- a branch at the caller: x > 3 holds on both paths
fn c_branch(a: i64) -> i64
    mut t = 4
    if a > 3
        t = a
    end
    return a_amp(t, t)
end

// --- a closure literal's clauses, judged at the call its higher-order
// function makes
fn apply_big(x: i64, f: fn(i64) -> i64) -> i64
    require x > 3
    return f(x)
end

fn c_clo(a: i64) -> i64
    require a > 3
    return apply_big(a, fn(n: i64) -> i64
        require n > 3
        require zero_it(&n)
        require n > 3
        return n
    end)
end

// --- the ensures: old() is read where the body starts, after every require

// x > 3 held before zero_it, not where old(x) is read: false at x = 4
fn e_old(x: i64) -> i64
    require x > 3
    require zero_it(&x)
    ensure old(x) > 3
    return 0
end

// false at x = 0: old(x) is 9
fn e_less(x: i64) -> i64
    require x < 3
    require set9(&x)
    ensure result > old(x)
    return 3
end

// false at p.n = 4
fn e_fld(p: *Counter) -> i64
    require p.n > 3
    require bump0(p)
    ensure old(p.n) > 3
    return 0
end

// the clause after the write holds where the body starts
fn e_after(x: i64) -> i64
    require set9(&x)
    require x < 10
    ensure result > old(x)
    return 10
end

struct Acct
    bal: i64
end

fn drain(a: *Acct) -> bool
    a.bal = 0 - 5
    return true
end

machine Bank
    state Open
    state Shut terminal

    // false at a.bal = 3: drain runs between the require and old()
    on pay(a: *Acct): Open -> Open
        require a.bal >= 1
        require drain(a)
        ensure old(a.bal) >= 1
    end

    on close: Open -> Shut
end
BLZ
{ cat "$TMP/rows.blz"; printf 'fn main()\nend\n'; } > "$TMP/verify.blz"
OUT=$("$BLITZC" verify verify.blz 2>&1) || fail "verify.blz must verify: $OUT"
# <status> <clause> <callee> <call> <caller>
row() {
    if [ "$1" = proven ]; then
        has "$OUT" "C001: Proven: require $2 of '$3' at $4 in '$5' [symbolic]"
    else
        has "$OUT" "C002: Runtime check: require $2 of '$3' at $4 in '$5'"
    fi
}
# Every row of one call, in clause order: <callee> <call> <caller> then
# <status>:<clause> pairs. A clause listed twice is two rows, so the list must
# be the call's rows exactly.
call() {
    local callee="$1" at="$2" caller="$3"; shift 3
    local got want=""
    got=$(grep -F " of '$callee' at $at in '$caller'" <<< "$OUT" | sed -E 's/^C001: Proven: require (.*) of .*$/proven:\1/; s/^C002: Runtime check: require (.*) of .*$/runtime:\1/')
    for r in "$@"; do want+="$r"$'\n'; done
    [ "$got"$'\n' = "$want" ] || fail "rows of $callee at $at in $caller:
--- want ---
$want--- got ---
$got"
}

# write between two reads: the read before stays proven, the read after is a
# runtime check, the read of another place stays proven
call a_amp "a_amp(x, y)" c_amp "proven:x > 3" "runtime:zero_it(&x)" "runtime:x > 3" "proven:y > 3"
call a_deep "a_deep(x, y)" c_amp "proven:x > 3" "runtime:zero2(&x)" "runtime:x > 3" "proven:y > 3"
call a_eff "a_eff(b, y)" c_eff "proven:b > 3" "runtime:put0(&b)" "runtime:b > 3" "proven:y > 3"
call a_val "a_val(s, y)" c_val "proven:s.n > 3" "runtime:bump0(&s)" "runtime:s.n > 3" "proven:y > 3"
# (c_ptr requires `p.n > 3` and calls a_fld first, before anything may write p.n)
call a_fld "a_fld(p, y)" c_ptr "proven:p.n > 3" "runtime:bump0(p)" "runtime:p.n > 3" "proven:y > 3"
call a_alias "a_alias(p, q, y)" c_ptr "runtime:p.n > 3" "runtime:bump0(q)" "runtime:p.n > 3" "proven:y > 3"
# a write through a pointer cannot reach the callee's own copy
call a_other "a_other(s, q, y)" c_val "proven:y > 3" "runtime:bump0(q)" "proven:s.n > 3"
# write first
call b_amp "b_amp(x, y)" c_amp "runtime:zero_it(&x)" "runtime:x > 3" "proven:y > 3"
call b_deep "b_deep(x, y)" c_amp "runtime:zero2(&x)" "runtime:x > 3" "proven:y > 3"
call b_eff "b_eff(b, y)" c_eff "runtime:put0(&b)" "runtime:b > 3" "proven:y > 3"
call b_val "b_val(s, y)" c_val "runtime:bump0(&s)" "runtime:s.n > 3" "proven:y > 3"
call b_fld "b_fld(p, y)" c_ptr "runtime:bump0(p)" "runtime:p.n > 3" "proven:y > 3"
call b_alias "b_alias(p, q, y)" c_ptr "runtime:bump0(q)" "runtime:p.n > 3" "proven:y > 3"
# write last: every read is before it
call w_amp "w_amp(x, y)" c_amp "proven:x > 3" "proven:y > 3" "runtime:zero_it(&x)"
call w_val "w_val(s, y)" c_val "proven:s.n > 3" "proven:y > 3" "runtime:bump0(&s)"
# a branch at the caller
call a_amp "a_amp(t, t)" c_branch "proven:x > 3" "runtime:zero_it(&x)" "runtime:x > 3" "proven:y > 3"
# a closure literal's clauses
call "the closure passed to apply_big by c_clo, call 1" "f(x)" apply_big "proven:n > 3" "runtime:zero_it(&n)" "runtime:n > 3"
# the ensures
has "$OUT" "C002: Runtime check: ensure old(x) > 3 in 'e_old'"
has "$OUT" "C002: Runtime check: ensure result > old(x) in 'e_less'"
has "$OUT" "C002: Runtime check: ensure old(p.n) > 3 in 'e_fld'"
has "$OUT" "C001: Proven: ensure result > old(x) in 'e_after' [symbolic]"
has "$OUT" "C002: Runtime check: ensure old(a.bal) >= 1 in transition 'pay' of machine 'Bank'"
if grep -qF "E_CONTRACT_VACUOUS" <<< "$OUT"; then
    fail "no clause of the grid can never fail: $OUT"
fi

# Every runtime row above whose clause is false stops at its named input; every
# proven row runs at the edge its proof turns on.
{ cat "$TMP/rows.blz"; cat <<'BLZ'
test "a_amp at x = 4" stops "precondition: x > 3 (0 > 3)"
    a_amp(4, 4)
end

test "a_deep at x = 4" stops "precondition: x > 3 (0 > 3)"
    a_deep(4, 4)
end

test "a_eff at b = 9" stops "precondition: b > 3 (0 > 3)"
    a_eff(9, 4)
end

test "a_val at s.n = 5" stops "precondition: s.n > 3 (0 > 3)"
    a_val(Counter { n: 5 }, 4)
end

test "a_fld at p.n = 5" stops "precondition: p.n > 3 (0 > 3)"
    mut c = Counter { n: 5 }
    a_fld(&c, 4)
end

test "a_alias at p == q" stops "precondition: p.n > 3 (0 > 3)"
    mut c = Counter { n: 5 }
    a_alias(&c, &c, 4)
end

test "b_amp at x = 4" stops "precondition: x > 3 (0 > 3)"
    b_amp(4, 4)
end

test "b_deep at x = 4" stops "precondition: x > 3 (0 > 3)"
    b_deep(4, 4)
end

test "b_eff at b = 9" stops "precondition: b > 3 (0 > 3)"
    b_eff(9, 4)
end

test "b_val at s.n = 5" stops "precondition: s.n > 3 (0 > 3)"
    b_val(Counter { n: 5 }, 4)
end

test "b_fld at p.n = 5" stops "precondition: p.n > 3 (0 > 3)"
    mut c = Counter { n: 5 }
    b_fld(&c, 4)
end

test "b_alias at p == q" stops "precondition: p.n > 3 (0 > 3)"
    mut c = Counter { n: 5 }
    b_alias(&c, &c, 4)
end

test "c_branch at a = 5" stops "precondition: x > 3 (0 > 3)"
    c_branch(5)
end

test "c_clo at a = 5" stops "precondition: n > 3 (0 > 3)"
    c_clo(5)
end

test "e_old at x = 4" stops "postcondition: old(x) > 3 (0 > 3)"
    e_old(4)
end

test "e_less at x = 0" stops "postcondition: result > old(x) (3 > 9)"
    e_less(0)
end

test "e_fld at p.n = 4" stops "postcondition: old(p.n) > 3 (0 > 3)"
    mut c = Counter { n: 4 }
    e_fld(&c)
end

test "Bank.pay at a.bal = 3" stops "postcondition: old(a.bal) >= 1 (-5 >= 1)"
    mut a = Acct { bal: 3 }
    mut b = Bank { state: Bank.Open }
    Bank_pay(&b, &a)?
end

test "every proven row at its edge"
    mut c = Counter { n: 4 }
    mut d = Counter { n: 4 }
    assertEq(w_amp(4, 4), 0)?
    assertEq(w_val(Counter { n: 4 }, 4), 0)?
    assertEq(a_other(Counter { n: 4 }, &c, 4), 0)?
    assertEq(a_alias(&d, &c, 4) + b_alias(&d, &c, 4), 0)?
    assertEq(e_after(0), 10)?
end
BLZ
} > "$TMP/run.blz"
RUN=$("$REPO/blitz.sh" test run.blz 2>&1) || fail "every row must behave at its input: $RUN"
has "$RUN" "test result: ok. 19 passed; 0 failed"

echo "PASS: api_test_contract_clause_writes"
exit 0
