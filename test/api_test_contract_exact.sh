#!/usr/bin/env bash
# The contract prover reasons about EXACTLY the expression written, or it proves
# nothing: a term, an assignment, or an i64 that does not fit is never dropped
# or wrapped — the clause becomes a runtime check (C002) instead.
#
# Each false_* function below carries a contract that is FALSE for some input
# satisfying its `require`. Each was reported `C001: Proven` before, because:
#   false_17_terms   the 17th term of a linear form was silently dropped
#                    (SymExpr held 16), so `S - x >= 0` became `S >= 0`
#   false_33rd_write the 33rd assignment was dropped (SubstMap held 32), so the
#                    write `n = 0 - 1` was invisible and n read as unchanged
#   false_wrapped    the folded constant -I64_MAX - 2 wrapped to +I64_MAX
#   false_float_step a float was reasoned about as an integer: `b.v + 1 >
#                    b.v` is false at b.v = 1e17, where adding 1 changes
#                    nothing; and over the integers `x > y` and `x < y + 1`
#                    contradict, so `float_between` was E_CONTRACT_VACUOUS
#                    for requires x = 0.5, y = 0 meets
# The true_* controls must stay proven, so the fix is not "prove less". Each
# control's ensure depends on a write of the body (`x = x - 1`, `n = n + 1`):
# a clause a require already holds on an input the body never writes is not a
# proof but E_CONTRACT_VACUOUS (R70 R7.3), and a control that could
# be proved from nothing would prove nothing about the engine.
#
# Needs the api_test shape: the subject is the verifier's verdict, which a
# `test` block never sees (a runtime guard is emitted either way).
set -uo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="${1:?usage: api_test_contract_exact.sh <blitzc>}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

P16="a1: i64, a2: i64, a3: i64, a4: i64, a5: i64, a6: i64, a7: i64, a8: i64, a9: i64, a10: i64, a11: i64, a12: i64, a13: i64, a14: i64, a15: i64, a16: i64"
S16="a1 + a2 + a3 + a4 + a5 + a6 + a7 + a8 + a9 + a10 + a11 + a12 + a13 + a14 + a15 + a16"
{
    echo 'struct P'
    echo '    v: i64'
    echo 'end'
    echo
    echo "fn false_17_terms($P16, x: i64) -> Result<i64>"
    echo "    require $S16 - x >= 0"
    echo "    ensure $S16 >= 0"
    echo '    return Ok(x)'
    echo 'end'
    echo
    echo "fn true_17_terms($P16, x: i64) -> Result<i64>"
    echo "    require $S16 - x >= 0"
    echo "    ensure $S16 - x >= 1"
    echo '    x = x - 1'
    echo '    return Ok(x)'
    echo 'end'
    echo
    echo 'fn false_33rd_write(p: *P, n: i64) -> Result<i64>'
    echo '    require n >= 0'
    echo '    ensure n >= 0'
    for i in $(seq 1 32); do echo "    p.v = $i"; done
    echo '    n = 0 - 1'
    echo '    return Ok(n)'
    echo 'end'
    echo
    echo 'fn true_33rd_write(p: *P, n: i64) -> Result<i64>'
    echo '    require n >= 0'
    echo '    ensure n >= 1'
    for i in $(seq 1 32); do echo "    p.v = $i"; done
    echo '    n = n + 1'
    echo '    return Ok(n)'
    echo 'end'
    echo
    echo 'fn false_wrapped(x: i64) -> Result<i64>'
    echo '    require x >= 0'
    echo '    ensure x - 9223372036854775807 - 2 >= 0'
    echo '    return Ok(x)'
    echo 'end'
    echo
    echo 'fn true_near_limit(x: i64) -> Result<i64>'
    echo '    require x >= 0'
    echo '    ensure x + 9223372036854775807 - 9223372036854775807 >= 1'
    echo '    x = x + 1'
    echo '    return Ok(x)'
    echo 'end'
    echo
    echo 'struct Box'
    echo '    v: f64'
    echo 'end'
    echo
    echo 'fn false_float_step(b: *Box) -> Result<i64>'
    echo '    ensure b.v > old(b.v)'
    echo '    b.v = b.v + 1'
    echo '    return Ok(0)'
    echo 'end'
    echo
    echo 'fn float_between(x: f64, y: f64) -> f64'
    echo '    require x > y'
    echo '    require x < y + 1'
    echo '    return x - y'
    echo 'end'
    echo
    echo 'fn main()'
    echo 'end'
} > "$TMP/c.blz"

OUT=$("$BLITZC" "$TMP/c.blz" "$TMP/c.c" 2>&1) || fail "the fixture did not compile: $OUT"

verdict() {   # verdict <fn> → C001 | C002 | none
    local line
    line=$(printf '%s\n' "$OUT" | grep -E "ensure .* in '$1'" | head -1)
    case "$line" in
        C001:*) echo C001 ;;
        C002:*) echo C002 ;;
        *)      echo none ;;
    esac
}

for f in false_17_terms false_33rd_write false_wrapped false_float_step; do
    [ "$(verdict "$f")" = "C002" ] || fail "$f: a false contract must be a runtime check, got $(verdict "$f")"
done
for f in true_17_terms true_33rd_write true_near_limit; do
    [ "$(verdict "$f")" = "C001" ] || fail "$f: a provable contract must stay proven, got $(verdict "$f")"
done
# x = 0.5, y = 0 meets both requires: over the floats they are no contradiction.
grep -q "in 'float_between'" <<< "$OUT" && fail "float_between: x > y and x < y + 1 hold together at x = 0.5, y = 0: $OUT"
exit 0
