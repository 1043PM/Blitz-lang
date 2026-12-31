#!/usr/bin/env bash
# A callee that declares `Result<T>` is checked against its ensures at each
# `Ok` return, its `result` the payload (CodeGen_return_kind): where its call
# returned `Ok`, each non-vacuous ensure is a fact about the call's value, the
# operands and the places it reaches through a pointer, as for any call
# (CV_path_return). Past the call, the path may have returned `Error`, so the
# facts are held for an `Ok` arm on the call's value (CVOk, CV_ok_arm): a
# `match` on the call or on a name bound to it, an `if const Ok(v) = …`; the
# payload the arm binds is the call's value. The `Error` arm and a wildcard
# take none of it; past the `match` only the paths through the `Ok` arm hold
# it, and a name rebound since the call no longer holds the value.
#
# The grid: a `match` on the call and on a name bound to it; the payload read
# in the `Ok` arm, the same require in the `Error` arm and after the `match`
# (and after it where the `Error` arm leaves), on the payload and on an
# operand; a rebound name (another call, a constructor, a branch); `if const`
# with an `else`; a guard (the facts before it, and the payload's guard fact
# with no ensure at all); a tag-only `Ok` arm and a wildcard; a runtime-checked
# false ensure, which stops at the callee; a field the callee writes through a
# pointer, read in the arm, after a write, through a bound name; a struct
# payload; a `Result` parameter.
#
# Pinned both ways: every proven row is listed, each with a runtime neighbour
# that stops at a named input; the false callee ensure stops at the callee;
# every proven row runs at its edge. The certificate reaches verify's verdicts.
#
# Needs the api_test shape: the subject is the verifier's verdict, which a
# `test` block never sees (the check is emitted either way).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:?usage: api_test_contract_result_arms.sh <blitzc>}"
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

// --- callees

enum Failure
    Small
end

// proven
fn rpos(x: i64) -> Result<i64>
    ensure result > 0
    if x < 1 return Error(Failure.Small, "small") end
    return Ok(x)
end

// about an operand
fn rchk(x: i64) -> Result<i64>
    ensure x > 0
    if x < 1 return Error(Failure.Small, "small") end
    return Ok(x)
end

// no ensure
fn rid(x: i64) -> Result<i64>
    return Ok(x)
end

// checked at run time, and false at x = 0
fn rsq(x: i64) -> Result<i64>
    ensure result > 0
    if x < 0 return Error(NumberError.OutOfRange, "negative") end
    return Ok(x * x)
end

// a field written through a pointer parameter
fn rbump(c: *Counter) -> Result<i64>
    ensure c.n > 0
    if c.n < 0 return Error(NumberError.OutOfRange, "negative") end
    c.n = c.n + 1
    return Ok(c.n)
end

// a struct payload
fn rmk(x: i64) -> Result<Pair>
    ensure result.a > 0
    if x < 0 return Error(NumberError.OutOfRange, "negative") end
    return Ok(Pair { a: x + 1, b: x })
end

// --- callers

// a match on the call: the payload in the Ok arm; the Error arm
fn r_direct(x: i64) -> i64
    match rpos(x)
        case Ok(v) => return need(v)
        case Error(e) => return 0
    end
end

fn r_err(x: i64) -> i64
    match rchk(x)
        case Ok(v) => return v
        case Error(e) => return need(x)
    end
end

// a match on a name bound to the call
fn r_local(x: i64) -> i64
    const r = rpos(x)
    const k = x + 1
    match r
        case Ok(v) => return need(v)
        case Error(e) => return k
    end
end

// rebound between the call and the match: another call, a constructor, a branch
fn r_rebound(x: i64) -> i64
    mut r = rpos(x)
    _ = r
    r = rid(x)
    match r
        case Ok(v) => return need(v)
        case Error(e) => return 0
    end
end

fn r_rebound_ctor(x: i64) -> i64
    mut r = rpos(x)
    _ = r
    r = Ok(x)
    match r
        case Ok(v) => return need(v)
        case Error(e) => return 0
    end
end

fn r_rebound_branch(x: i64, c: bool) -> i64
    mut r = rpos(x)
    if c r = rid(x) end
    match r
        case Ok(v) => return need(v)
        case Error(e) => return 0
    end
end

// after the match: where the Error arm runs on, and where it leaves
fn r_after_f(x: i64) -> i64
    mut y = 0
    match rpos(x)
        case Ok(v) => y = v
        case Error(e) => y = 0
    end
    return need(y)
end

fn r_after(x: i64) -> i64
    mut y = 0
    match rpos(x)
        case Ok(v) => y = v
        case Error(e) => return 1
    end
    return need(y)
end

fn r_after_op_f(x: i64) -> i64
    match rchk(x)
        case Ok(v) => println(v)
        case Error(e) => println(e)
    end
    return need(x)
end

fn r_after_op(x: i64) -> i64
    match rchk(x)
        case Ok(v) => println(v)
        case Error(e) => return 1
    end
    return need(x)
end

// if const, with an else
fn r_ifc(x: i64) -> i64
    if const Ok(v) = rpos(x)
        return need(v)
    else
        return need(x)
    end
end

// a guard: the facts hold in it; the payload is the call's value in it
fn r_guard(x: i64) -> i64
    match rpos(x)
        case Ok(v) if need(v) > 3 => return 3
        case Ok(v) => return need(v)
        case Error(e) => return 0
    end
end

fn r_guard_f(x: i64) -> i64
    match rid(x)
        case Ok(v) if need(v) > 3 => return 3
        case Ok(v) => return v
        case Error(e) => return 0
    end
end

fn r_guard_fact(x: i64) -> i64
    match rid(x)
        case Ok(v) if v > 5 => return need6(v)
        case Ok(v) => return v
        case Error(e) => return 0
    end
end

fn r_guard_fact_f(x: i64) -> i64
    match rid(x)
        case Ok(v) if v > 4 => return need6(v)
        case Ok(v) => return v
        case Error(e) => return 0
    end
end

// a tag-only Ok arm; a wildcard
fn r_tag(x: i64) -> i64
    match rchk(x)
        case Ok => return need(x)
        case Error(e) => return 0
    end
end

fn r_wild(x: i64) -> i64
    match rchk(x)
        case Ok(v) if v > 100 => return 1
        case _ => return need(x)
    end
end

// a runtime-checked false ensure: assumed, and stops at the callee
fn r_false(x: i64) -> i64
    match rsq(x)
        case Ok(v) => return need(v)
        case Error(e) => return 0
    end
end

// a place: in the Ok arm, in the Error arm, through a bound name, after a write
fn r_place(c: *Counter) -> i64
    match rbump(c)
        case Ok(v) => return need(c.n)
        case Error(e) => return 0
    end
end

fn r_place_err(c: *Counter) -> i64
    match rbump(c)
        case Ok(v) => return v
        case Error(e) => return need(c.n)
    end
end

fn r_place_local(c: *Counter) -> i64
    const r = rbump(c)
    match r
        case Ok(v) => return need(c.n)
        case Error(e) => return 0
    end
end

fn r_place_zap(c: *Counter) -> i64
    const r = rbump(c)
    c.n = 0
    match r
        case Ok(v) => return need(c.n)
        case Error(e) => return 0
    end
end

// a struct payload
fn r_struct(x: i64) -> i64
    match rmk(x)
        case Ok(p) => return need(p.a)
        case Error(e) => return 0
    end
end

fn r_struct_f(x: i64) -> i64
    match rmk(x)
        case Ok(p) => return need(p.b)
        case Error(e) => return 0
    end
end

// a Result parameter: no call's value
fn r_param(r: Result<i64>) -> i64
    match r
        case Ok(v) => return need(v)
        case Error(e) => return 0
    end
end
BLZ

{ cat "$TMP/rows.blz"; printf 'fn main()\nend\n'; } > "$TMP/verify.blz"
OUT=$("$BLITZC" verify verify.blz 2>&1) || fail "verify.blz must verify: $OUT"
# the callees
has "$OUT" "C001: Proven: ensure result > 0 in 'rpos' [symbolic]"
has "$OUT" "C002: Runtime check: ensure result > 0 in 'rsq'"
# a match on the call: the payload in the Ok arm; the Error arm
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(v) in 'r_direct' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(x) in 'r_err'"
# a match on a bound name; rebound since
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(v) in 'r_local' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(v) in 'r_rebound'"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(v) in 'r_rebound_ctor'"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(v) in 'r_rebound_branch'"
# after the match
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(y) in 'r_after_f'"
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(y) in 'r_after' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(x) in 'r_after_op_f'"
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(x) in 'r_after_op' [symbolic]"
# if const, with an else
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(v) in 'r_ifc' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(x) in 'r_ifc'"
# a guard
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(v) in 'r_guard' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(v) in 'r_guard_f'"
has "$OUT" "C001: Proven: require n > 5 of 'need6' at need6(v) in 'r_guard_fact' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 5 of 'need6' at need6(v) in 'r_guard_fact_f'"
# a tag-only Ok arm; a wildcard
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(x) in 'r_tag' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(x) in 'r_wild'"
# a runtime-checked false ensure
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(v) in 'r_false' [symbolic]"
# a place
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(c.n) in 'r_place' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(c.n) in 'r_place_err'"
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(c.n) in 'r_place_local' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(c.n) in 'r_place_zap'"
# a struct payload
has "$OUT" "C001: Proven: require n > 0 of 'need' at need(p.a) in 'r_struct' [symbolic]"
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(p.b) in 'r_struct_f'"
# a Result parameter
has "$OUT" "C002: Runtime check: require n > 0 of 'need' at need(v) in 'r_param'"
# Every proven call site is one listed above.
NP=$(grep -c "^C001: Proven: require" <<< "$OUT")
[ "$NP" = "13" ] || fail "13 proven call sites expected, $NP:
$OUT"
if grep -qF "E_CONTRACT_VACUOUS" <<< "$OUT"; then
    fail "no clause of the grid is vacuous: $OUT"
fi
# The certificate reaches the same verdicts.
CERT=$("$BLITZC" cert verify.blz) || fail "blz cert failed: $CERT"
CP=$(jq '[.call_sites[] | select(.status == "proven" and ((.file // "") | startswith("std/") | not))] | length' <<< "$CERT")
[ "$NP" = "$CP" ] || fail "verify proves $NP call sites, the certificate $CP"

# Every runtime neighbour stops at its named input, the false callee ensure at
# the callee; every proven row runs at its edge.
{ cat "$TMP/rows.blz"; cat <<'BLZ'

test "r_err at x = 0" stops "precondition: n > 0 (0 > 0)"
    r_err(0)
end

test "r_rebound at x = 0" stops "precondition: n > 0 (0 > 0)"
    r_rebound(0)
end

test "r_rebound_ctor at x = 0" stops "precondition: n > 0 (0 > 0)"
    r_rebound_ctor(0)
end

test "r_rebound_branch at x = 0, c = true" stops "precondition: n > 0 (0 > 0)"
    r_rebound_branch(0, true)
end

test "r_after_f at x = 0" stops "precondition: n > 0 (0 > 0)"
    r_after_f(0)
end

test "r_after_op_f at x = 0" stops "precondition: n > 0 (0 > 0)"
    r_after_op_f(0)
end

test "r_ifc at x = 0" stops "precondition: n > 0 (0 > 0)"
    r_ifc(0)
end

test "r_guard_f at x = 0" stops "precondition: n > 0 (0 > 0)"
    r_guard_f(0)
end

test "r_guard_fact_f at x = 5" stops "precondition: n > 5 (5 > 5)"
    r_guard_fact_f(5)
end

test "r_wild at x = 0" stops "precondition: n > 0 (0 > 0)"
    r_wild(0)
end

test "r_false at x = 0 stops at the callee's ensure" stops "postcondition: result > 0 (0 > 0)"
    r_false(0)
end

test "r_place_err at c.n = -1" stops "precondition: n > 0 (-1 > 0)"
    mut c = Counter { n: 0 - 1 }
    r_place_err(&c)
end

test "r_place_zap at c.n = 0" stops "precondition: n > 0 (0 > 0)"
    mut c = Counter { n: 0 }
    r_place_zap(&c)
end

test "r_struct_f at x = 0" stops "precondition: n > 0 (0 > 0)"
    r_struct_f(0)
end

test "r_param at Ok(0)" stops "precondition: n > 0 (0 > 0)"
    r_param(Ok(0))
end

test "every proven row at its edge"
    mut c = Counter { n: 0 }
    mut d = Counter { n: 0 }
    assertEq(r_direct(1), 1)?
    assertEq(r_direct(0), 0)?
    assertEq(r_local(1), 1)?
    assertEq(r_after(1), 1)?
    assertEq(r_after(0), 1)?
    assertEq(r_after_op(1), 1)?
    assertEq(r_after_op(0), 1)?
    assertEq(r_ifc(1), 1)?
    assertEq(r_guard(1), 1)?
    assertEq(r_guard(4), 3)?
    assertEq(r_guard_fact(6), 6)?
    assertEq(r_tag(1), 1)?
    assertEq(r_false(1), 1)?
    assertEq(r_place(&c), 1)?
    assertEq(r_place_local(&d), 1)?
    assertEq(r_struct(0), 1)?
end
BLZ
} > "$TMP/run.blz"
RUN=$("$REPO/blitz.sh" test run.blz 2>&1) || fail "every row must behave at its input: $RUN"
has "$RUN" "test result: ok. 16 passed; 0 failed"

echo "PASS: api_test_contract_result_arms"
exit 0
