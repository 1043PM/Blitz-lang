#!/usr/bin/env bash
# Each proof rule of the contract prover (check_implied_proof), each comparison
# it lowers, and each sibling verdict it reaches, pinned on both sides of its
# boundary: a clause the rule proves, and the nearest clause it must NOT prove.
#
# The prover is deliberately incomplete — a clause it cannot prove is a runtime
# check (C002), which costs a check — but it must never prove a clause that is
# false for some input: the certificate would count a guard as a guarantee. So
# every C001 below has a C002 neighbour that differs by one unit or one
# operator, and the C002 is false on a concrete input (named beside it).
#
# Rules (R70 R7.3 for the vacuous verdicts):
#   equality    a hypothesis `h == 0` makes a goal that is ±h plus a constant
#               that constant; a `h >= 0` hypothesis never proves `==`
#   not-equal   `goal != 0` from a lower bound above zero, or from an upper
#               bound below zero (the goal is a constant minus a bound)
#   two summed  a goal two `>=` hypotheses bound together, a strict one lending
#               a unit of slack; the proof names both
#   operators   every comparison the lowering accepts, with its own direction
#   lowering    scaling by a constant on either side, unary minus, a literal of
#               several digits, `old(e)` over a linear e
#   siblings    `require false`, and contradictions closed by an equality
#   transitions a machine transition's requires and ensures, which have no body
#
# Needs the api_test shape: the subject is the verifier's verdict, which a
# `test` block never sees (a runtime guard is emitted either way).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:?usage: api_test_contract_proof_rules.sh <blitzc>}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"
export BLITZ_HOME="$REPO"
unset BLITZ_VERIFY_STRICT
fail() { echo "FAIL: $*"; exit 1; }

# has <output> <line>: the output holds exactly that line.
has() { grep -qxF -- "$2" <<< "$1" || fail "missing: $2
--- output ---
$1"; }
# opens <output> <prefix>: some line of the output starts with the prefix (a
# vacuous verdict is pinned up to its reason; the advice after it is prose).
opens() {
    local l
    while IFS= read -r l; do [[ "$l" == "$2"* ]] && return 0; done <<< "$1"
    fail "no line starts with: $2
--- output ---
$1"
}
count() { grep -c -- "$2" <<< "$1" || true; }

# --- 1. proof rules over a function's ensures -------------------------------
cat > "$TMP/rules.blz" <<'BLZ'
struct Counter
    value: i64
end

// equality: the goal is the hypothesis plus a constant
fn eq_diff(c: *Counter)
    require c.value == 5
    ensure c.value == 6
    c.value = c.value + 1
end

// ... or a constant minus the hypothesis
fn eq_sum(c: *Counter)
    require c.value == 5
    ensure 11 - c.value == 5
    c.value = c.value + 1
end

// false at c.value = 5
fn eq_off_by_one(c: *Counter)
    require c.value == 5
    ensure c.value == 7
    c.value = c.value + 1
end

// false at c.value = 6: a lower bound is not an equality
fn eq_from_ge(c: *Counter)
    require c.value >= 5
    ensure c.value == 6
    c.value = c.value + 1
end

fn ne_from_eq(c: *Counter)
    require c.value == 5
    ensure c.value != 5
    c.value = c.value + 1
end

// not-equal from an upper bound: -old - 1 <= -1
fn ne_upper(c: *Counter)
    require c.value >= 0
    ensure c.value != 0
    c.value = 0 - c.value - 1
end

// false at c.value = 0: -old is 0 there
fn ne_upper_edge(c: *Counter)
    require c.value >= 0
    ensure c.value != 0
    c.value = 0 - c.value
end

// not-equal from a lower bound: old + 1 >= 1
fn ne_lower(c: *Counter)
    require c.value >= 0
    ensure c.value != 0
    c.value = c.value + 1
end

// two hypotheses summed
fn two_sum(c: *Counter, a: i64, b: i64)
    require a >= 0
    require b >= 0
    ensure c.value >= 0
    c.value = a + b
end

// a strict hypothesis lends a unit of slack
fn two_sum_strict(c: *Counter, a: i64, b: i64)
    require a > 0
    require b >= 0
    ensure c.value > 0
    c.value = a + b
end

// false at a = b = 0
fn two_sum_short(c: *Counter, a: i64, b: i64)
    require a >= 0
    require b >= 0
    ensure c.value > 0
    c.value = a + b
end

// the pair is the second and third hypothesis
fn two_sum_later(c: *Counter, a: i64, b: i64, d: i64)
    require d >= 0
    require a >= 0
    require b >= 0
    ensure c.value >= 0
    c.value = a + b
end

// the operators, each in its own direction
fn op_le(c: *Counter)
    require c.value <= 4
    ensure c.value <= 5
    c.value = c.value + 1
end

fn op_lt(c: *Counter)
    require c.value <= 4
    ensure c.value < 6
    c.value = c.value + 1
end

// false at c.value = 4
fn op_lt_edge(c: *Counter)
    require c.value <= 4
    ensure c.value < 5
    c.value = c.value + 1
end

fn op_gt(c: *Counter)
    require c.value > 4
    ensure c.value > 5
    c.value = c.value + 1
end

// false at c.value = 5
fn op_gt_edge(c: *Counter)
    require c.value > 4
    ensure c.value > 6
    c.value = c.value + 1
end

// lowering: scaling on either side, unary minus, several digits, old()
fn scale_left(c: *Counter)
    ensure c.value == 2 * old(c.value)
    c.value = 2 * c.value
end

fn scale_right(c: *Counter)
    ensure c.value == 3 * old(c.value)
    c.value = c.value * 3
end

// false at c.value = 1
fn scale_wrong(c: *Counter)
    ensure c.value == 2 * old(c.value)
    c.value = c.value * 3
end

fn negate(c: *Counter)
    require c.value >= 1
    ensure c.value <= 0 - 1
    c.value = -c.value
end

fn digits(c: *Counter)
    require c.value >= 90
    ensure c.value >= 109
    c.value = c.value + 19
end

// false at c.value = 90
fn digits_edge(c: *Counter)
    require c.value >= 90
    ensure c.value >= 110
    c.value = c.value + 19
end

fn old_scaled(c: *Counter)
    ensure c.value == 2 * old(c.value) + 1
    c.value = c.value + c.value + 1
end

// false at c.value = 0
fn old_wrong(c: *Counter)
    ensure c.value == 2 * old(c.value)
    c.value = c.value + c.value + 1
end

fn old_const(c: *Counter)
    ensure c.value == old(c.value + 5)
    c.value = c.value + 5
end

fn main()
end
BLZ
OUT=$("$BLITZC" verify rules.blz 2>&1) || fail "rules.blz must verify: $OUT"
has "$OUT" "C001: Proven: ensure c.value == 6 in 'eq_diff' [symbolic]"
has "$OUT" "C001: Proven: ensure 11 - c.value == 5 in 'eq_sum' [symbolic]"
has "$OUT" "C002: Runtime check: ensure c.value == 7 in 'eq_off_by_one'"
has "$OUT" "C002: Runtime check: ensure c.value == 6 in 'eq_from_ge'"
has "$OUT" "C001: Proven: ensure c.value != 5 in 'ne_from_eq' [symbolic]"
has "$OUT" "C001: Proven: ensure c.value != 0 in 'ne_upper' [symbolic]"
has "$OUT" "C002: Runtime check: ensure c.value != 0 in 'ne_upper_edge'"
has "$OUT" "C001: Proven: ensure c.value != 0 in 'ne_lower' [symbolic]"
has "$OUT" "C001: Proven: ensure c.value >= 0 in 'two_sum' [symbolic]"
has "$OUT" "C001: Proven: ensure c.value > 0 in 'two_sum_strict' [symbolic]"
has "$OUT" "C002: Runtime check: ensure c.value > 0 in 'two_sum_short'"
has "$OUT" "C001: Proven: ensure c.value >= 0 in 'two_sum_later' [symbolic]"
has "$OUT" "C001: Proven: ensure c.value <= 5 in 'op_le' [symbolic]"
has "$OUT" "C001: Proven: ensure c.value < 6 in 'op_lt' [symbolic]"
has "$OUT" "C002: Runtime check: ensure c.value < 5 in 'op_lt_edge'"
has "$OUT" "C001: Proven: ensure c.value > 5 in 'op_gt' [symbolic]"
has "$OUT" "C002: Runtime check: ensure c.value > 6 in 'op_gt_edge'"
has "$OUT" "C001: Proven: ensure c.value == 2 * old(c.value) in 'scale_left' [symbolic]"
has "$OUT" "C001: Proven: ensure c.value == 3 * old(c.value) in 'scale_right' [symbolic]"
has "$OUT" "C002: Runtime check: ensure c.value == 2 * old(c.value) in 'scale_wrong'"
has "$OUT" "C001: Proven: ensure c.value <= 0 - 1 in 'negate' [symbolic]"
has "$OUT" "C001: Proven: ensure c.value >= 109 in 'digits' [symbolic]"
has "$OUT" "C002: Runtime check: ensure c.value >= 110 in 'digits_edge'"
has "$OUT" "C001: Proven: ensure c.value == 2 * old(c.value) + 1 in 'old_scaled' [symbolic]"
has "$OUT" "C002: Runtime check: ensure c.value == 2 * old(c.value) in 'old_wrong'"
has "$OUT" "C001: Proven: ensure c.value == old(c.value + 5) in 'old_const' [symbolic]"
has "$OUT" "OK: rules.blz verified: 0 state machines, 0 compositions, 51 contract clauses (17 proven, 9 checked at runtime, 25 caller-enforced), 0 call-site obligations (0 proven, 0 checked at runtime), no lifetime errors"

# --- 2. sibling verdicts: a clause its siblings rule out, or already hold ----
cat > "$TMP/siblings.blz" <<'BLZ'
fn never_false(n: i64) -> i64
    require false
    return n
end

fn eq_then_ne(n: i64) -> i64
    require n == 5
    require n != 5
    return n
end

fn eq_then_ge(n: i64) -> i64
    require n == 5
    require n >= 6
    return n
end

fn eq_then_le(n: i64) -> i64
    require n == 5
    require n <= 4
    return n
end

fn ge_then_lt(n: i64) -> i64
    require n >= 0
    require n < 0
    return n
end

// n = 0 meets both: not a contradiction
fn ge_then_le(n: i64) -> i64
    require n >= 0
    require n <= 0
    return n
end

fn eq_holds_ge(n: i64) -> i64
    require n == 5
    require n >= 5
    return n
end

fn two_named(a: i64, b: i64) -> i64
    require a >= 0
    require b >= 0
    ensure a + b >= 0
    return a + b
end

struct Gate
    open: bool
    count: i64
end

// a bool field is no comparison: the prover reads nothing into it
fn bool_field(g: *Gate)
    require g.open
    ensure g.open
    g.count = g.count + 1
end

fn main()
end
BLZ
OUT2=$("$BLITZC" verify siblings.blz 2>&1) && fail "siblings.blz must fail verify on its vacuous clauses: $OUT2"
opens "$OUT2" "E_CONTRACT_VACUOUS: require false in 'never_false' can never hold: it is false for every value of its names, so no call satisfies the contract"
opens "$OUT2" "E_CONTRACT_VACUOUS: require n != 5 in 'eq_then_ne' can never hold: require n == 5 (line 7) rules it out,"
opens "$OUT2" "E_CONTRACT_VACUOUS: require n >= 6 in 'eq_then_ge' can never hold: require n == 5 (line 13) rules it out,"
opens "$OUT2" "E_CONTRACT_VACUOUS: require n <= 4 in 'eq_then_le' can never hold: require n == 5 (line 19) rules it out,"
opens "$OUT2" "E_CONTRACT_VACUOUS: require n < 0 in 'ge_then_lt' can never hold: require n >= 0 (line 25) rules it out,"
opens "$OUT2" "E_CONTRACT_VACUOUS: require n >= 5 in 'eq_holds_ge' can never fail: it follows from require n == 5 (line 38), so it checks nothing"
opens "$OUT2" "E_CONTRACT_VACUOUS: ensure a + b >= 0 in 'two_named' can never fail: it follows from require a >= 0 (line 44) and require b >= 0 (line 45) with no fact about the body, so it checks nothing"
has "$OUT2" "C002: Runtime check: ensure g.open in 'bool_field'"
grep -q "in 'ge_then_le'" <<< "$OUT2" && fail "n >= 0 and n <= 0 hold together at n = 0: $OUT2"
[ "$(count "$OUT2" "^E_CONTRACT_VACUOUS")" -eq 7 ] || fail "expected exactly 7 vacuous clauses: $OUT2"

# --- 3. a transition's contracts: requires checked, ensures vacuous or checked
cat > "$TMP/transitions.blz" <<'BLZ'
struct Account
    balance: i64
end

machine Bank
    state Active
    state Closed terminal

    on deposit(account: *Account, amount: i64): Active -> Active
        require amount > 0
        require amount >= 0
    end

    on withdraw(account: *Account, amount: i64): Active -> Active
        require amount > 0
        require account.balance >= amount
        ensure account.balance >= amount
        ensure account.balance >= 1
        ensure account.balance >= amount + 1
        ensure account.balance * amount >= 0
    end

    on close: Active -> Closed
end

fn main()
end
BLZ
OUT3=$("$BLITZC" verify transitions.blz 2>&1) && fail "transitions.blz must fail verify on its vacuous clauses: $OUT3"
has "$OUT3" "C002: Runtime check: require amount > 0 in transition 'deposit' of machine 'Bank'"
opens "$OUT3" "E_CONTRACT_VACUOUS: require amount >= 0 in transition 'deposit' of machine 'Bank' can never fail: it follows from require amount > 0 (line 10), so it checks nothing"
has "$OUT3" "C002: Runtime check: require amount > 0 in transition 'withdraw' of machine 'Bank'"
has "$OUT3" "C002: Runtime check: require account.balance >= amount in transition 'withdraw' of machine 'Bank'"
opens "$OUT3" "E_CONTRACT_VACUOUS: ensure account.balance >= amount in transition 'withdraw' of machine 'Bank' can never fail: it follows from require account.balance >= amount (line 16) with no fact about the transition, so it checks nothing"
opens "$OUT3" "E_CONTRACT_VACUOUS: ensure account.balance >= 1 in transition 'withdraw' of machine 'Bank' can never fail: it follows from require amount > 0 (line 15) and require account.balance >= amount (line 16) with no fact about the transition, so it checks nothing"
# false at balance = amount = 1; and a product of two names is not linear
has "$OUT3" "C002: Runtime check: ensure account.balance >= amount + 1 in transition 'withdraw' of machine 'Bank'"
has "$OUT3" "C002: Runtime check: ensure account.balance * amount >= 0 in transition 'withdraw' of machine 'Bank'"
grep -q "^C001" <<< "$OUT3" && fail "a transition ensure is never proven — it has no body to prove it from: $OUT3"
[ "$(count "$OUT3" "^E_CONTRACT_VACUOUS")" -eq 3 ] || fail "expected exactly 3 vacuous clauses: $OUT3"

# --- A `!=` beside a bound that touches zero, and an equality beside another fact
cat > facts.blz <<'BLZ'
fn p_ne_ge(n: i64) -> i64
    require n >= 0
    require n != 0
    ensure result > 0
    return n
end

// `0 - n != 0` is `n != 0`, and `n <= 0` with it is `n < 0`
fn p_ne_flipped(n: i64) -> i64
    require n <= 0
    require 0 - n != 0
    ensure result < 0
    return n
end

fn p_ne_two(n: i64, m: i64) -> i64
    require n >= m
    require n != m
    require m >= 0
    ensure result > 0
    return n
end

fn p_eq_ge(x: i64, y: i64) -> i64
    require x == y + 1
    require y > 0
    ensure result > 1
    return x
end

fn p_eq_le(x: i64, y: i64) -> i64
    require x == y + 1
    require y < 5
    ensure result <= 5
    return x
end

fn p_eq_eq(x: i64, y: i64) -> i64
    require x == y + 1
    require y == 4
    ensure result == 5
    return x
end

// false at n = 0
fn r_ne_other(n: i64) -> i64
    require n >= 0
    require n != 1
    ensure result != 0
    return n
end

// false at n = 1
fn r_ne_twice(n: i64) -> i64
    require n >= 0
    require n != 0
    ensure result > 1
    return n
end

// false at n = -1
fn r_ne_alone(n: i64) -> i64
    require n != 0
    ensure result > 0
    return n
end

// false at x = 2, y = 1
fn r_eq_ge(x: i64, y: i64) -> i64
    require x == y + 1
    require y > 0
    ensure result > 2
    return x
end

// false at x = 5, y = 4
fn r_eq_le(x: i64, y: i64) -> i64
    require x == y + 1
    require y < 5
    ensure result < 5
    return x
end

// false at every input the requires let in
fn r_eq_eq(x: i64, y: i64) -> i64
    require x == y + 1
    require y == 4
    ensure result == 6
    return x
end

fn main()
end
BLZ
FACTS=$("$BLITZC" verify facts.blz 2>&1) || fail "facts.blz must verify: $FACTS"
for f in p_ne_ge p_ne_flipped p_ne_two p_eq_ge p_eq_le p_eq_eq; do
    grep -q "^C001: Proven: ensure .* in '$f' \[" <<< "$FACTS" || fail "$f must be proven: $FACTS"
done
for f in r_ne_other r_ne_twice r_ne_alone r_eq_ge r_eq_le r_eq_eq; do
    grep -q "^C002: Runtime check: ensure .* in '$f'" <<< "$FACTS" || fail "$f is false for some input: $FACTS"
done
# A vacuous verdict names every fact it rests on, the `!=` too.
cat > why.blz <<'BLZ'
fn w(n: i64) -> i64
    require n >= 0
    require n != 0
    require n > 0
    ensure result == n
    return n
end

fn main()
end
BLZ
WHY=$("$BLITZC" verify why.blz 2>&1)
grep -qF "it follows from require n >= 0 (line 2) and require n != 0 (line 3)" <<< "$WHY" || fail "the reason must name both facts: $WHY"

echo "PASS: api_test_contract_proof_rules"
exit 0
