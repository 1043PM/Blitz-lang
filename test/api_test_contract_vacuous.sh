#!/usr/bin/env bash
# A contract clause the prover discharges from no fact about the body checks
# nothing, and the certificate must not count it as proven coverage
# (R70 R7.3, V12 T4): it is E_CONTRACT_VACUOUS, read off the
# prover — the same engine that proves a clause, asked with every fact about the
# body withheld — never off a list of spellings. A clause its sibling clauses
# rule out can never hold, so no input meets the contract: reported once, at the
# clause that closes the contradiction. The verdict commands fail on one (`blz
# verify`, text and --json, the api's `verify`, every compile under
# BLITZ_VERIFY_STRICT=1 — which `blz check` sets); a build (`blz run`, `blz
# test`) warns on stderr and continues, the split chosen for V004-PARTIAL (#33).
# A clause the prover proves FROM a hypothesis about the body is not vacuous,
# and stays C001. Two shapes the engine used to prove unsoundly (`n > 0` and
# `n != 0` from `n >= 0`, both false at n = 0) are runtime checks now.
# EVIDENCE(src-contracts): a clause that nothing can violate is E_CONTRACT_VACUOUS
set -euo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$1"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
# The suite may itself run under `blz check`'s strict setting; each case below
# states the setting it is about.
unset BLITZ_VERIFY_STRICT
fail() { echo "FAIL: $*"; exit 1; }
cd "$TMP"

# One clause per vacuous shape: a tautology on the returned value, the trivial
# literal, an ensure a require already holds on an input the body never writes,
# a require a sibling already holds, a require its sibling rules out, and an
# invariant that holds by arithmetic. `invariant balance >= 0` beside it is a
# real guard and stays a runtime check.
cat > vacuous.blz <<'BLZ'
// vacuous clauses, one per shape
fn same(n: i64) -> i64
    ensure result == result
    return n
end

fn lit(n: i64) -> i64
    require true
    return n
end

fn echo_in(n: i64) -> i64
    require n >= 0
    ensure n >= 0
    return n
end

fn twice(n: i64) -> i64
    require n > 0
    require n >= 0
    return n
end

fn never(n: i64) -> i64
    require n > 0
    require n < 0
    ensure result >= 5
    return n
end

struct Account
    balance: i64
    invariant balance >= 0
    invariant balance + 1 > balance
end

fn main()
    println(same(1))
end
BLZ

# 1. `blz verify` fails, and each report names the clause, where it is, the
#    fact that made it true, and the form to write.
if OUT=$("$BLITZC" verify vacuous.blz 2>&1); then fail "verify must exit non-zero on a vacuous clause"; fi
grep -q "^E_CONTRACT_VACUOUS: ensure result == result in 'same' can never fail: it holds for every value of its names, so it checks nothing — an ensure states what the body guarantees: name \`result\` or a value the body writes, or remove the clause" <<< "$OUT" || fail "tautology not reported as vacuous: $OUT"
grep -q "^E_CONTRACT_VACUOUS: require true in 'lit' can never fail: it holds for every value of its names, so it checks nothing — remove it, or state what the caller must guarantee" <<< "$OUT" || fail "\`require true\` not reported as vacuous: $OUT"
grep -q "^E_CONTRACT_VACUOUS: ensure n >= 0 in 'echo_in' can never fail: it follows from require n >= 0 (line 13) with no fact about the body, so it checks nothing" <<< "$OUT" || fail "ensure held by a require on an unwritten input not reported: $OUT"
grep -q "^E_CONTRACT_VACUOUS: require n >= 0 in 'twice' can never fail: it follows from require n > 0 (line 19), so it checks nothing — remove it: a clause the others already hold states nothing new" <<< "$OUT" || fail "require held by a sibling not reported: $OUT"
grep -q "^E_CONTRACT_VACUOUS: require n < 0 in 'never' can never hold: require n > 0 (line 25) rules it out, so no call satisfies the contract and every clause of 'never' is vacuous — widen it, or drop the clause it contradicts" <<< "$OUT" || fail "contradictory require not reported: $OUT"
[ "$(grep -c "in 'never' can never hold" <<< "$OUT")" -eq 1 ] || fail "a contradiction is reported once, at the clause that closes it: $OUT"
grep -q "^E_CONTRACT_VACUOUS: invariant balance + 1 > balance in struct 'Account' can never fail: it holds for every value of its names, so it checks nothing — remove it, or state what every value of the struct must satisfy" <<< "$OUT" || fail "tautological invariant not reported: $OUT"
[ "$(grep -c "^E_CONTRACT_VACUOUS" <<< "$OUT")" -eq 6 ] || fail "expected exactly 6 vacuous clauses: $OUT"
grep -q "^C002: Runtime check: invariant balance >= 0 in struct 'Account'" <<< "$OUT" || fail "the real invariant beside a vacuous one is still a runtime check: $OUT"
grep -q "^C001" <<< "$OUT" && fail "a vacuous clause must never be C001: $OUT"
grep -q "^OK:" <<< "$OUT" && fail "a failed verification printed the OK verdict: $OUT"
grep -q "^warning:" <<< "$OUT" && fail "verify reported a vacuous clause as a warning: $OUT"

# 2. The same under --json: success false, one E_CONTRACT_VACUOUS error per
#    clause under the contract verifier's `c_` ids.
if JOUT=$("$BLITZC" verify vacuous.blz --json 2>/dev/null); then fail "verify --json must exit non-zero on a vacuous clause"; fi
jq -e '.success == false and .phase == "verify"' <<< "$JOUT" > /dev/null || fail "not a failure document: $JOUT"
jq -e '[.errors[] | select(.code == "E_CONTRACT_VACUOUS")] | length == 6' <<< "$JOUT" > /dev/null || fail "expected 6 E_CONTRACT_VACUOUS entries: $JOUT"
jq -e '.errors[0].id == "c_0" and .errors[0].line == 3 and (.errors[0].message | startswith("E_CONTRACT_VACUOUS: ensure result == result in '"'"'same'"'"'"))' <<< "$JOUT" > /dev/null || fail "the first error is the tautology, as c_0 at line 3: $JOUT"
jq -e '.fix_order == ["c_0","c_1","c_2","c_3","c_4","c_5"]' <<< "$JOUT" > /dev/null || fail "fix_order carries the contract ids: $JOUT"

# 3. A build warns and continues: `blz run` emits the C, exit 0, and every line
#    is marked a warning that says which commands fail on it.
rm -f out.c
ERR=$("$BLITZC" run vacuous.blz out.c 2>&1 >/dev/null) || fail "a build must continue past a vacuous clause: $ERR"
[ -s out.c ] || fail "the build emitted no C"
grep -q "^warning: E_CONTRACT_VACUOUS: ensure result == result in 'same' can never fail" <<< "$ERR" || fail "the build did not warn: $ERR"
grep -q "\`blz verify\` and \`blz check\` fail on it; this build continues$" <<< "$ERR" || fail "the warning does not say which commands fail on it: $ERR"
[ "$(grep -c "^warning: E_CONTRACT_VACUOUS" <<< "$ERR")" -eq 6 ] || fail "one warning per vacuous clause: $ERR"

# 4. Under BLITZ_VERIFY_STRICT=1 (what `blz check` sets) the same build fails,
#    with the error form.
if SOUT=$(BLITZ_VERIFY_STRICT=1 "$BLITZC" run vacuous.blz out.c 2>&1); then fail "a strict build must fail on a vacuous clause"; fi
grep -q "^E_CONTRACT_VACUOUS: ensure result == result in 'same'" <<< "$SOUT" || fail "strict build did not report the error form: $SOUT"
grep -q "^warning:" <<< "$SOUT" && fail "strict build reported a warning: $SOUT"

# 5. The certificate (api `full`, a build) records the clause as `vacuous`,
#    never as `proven`, and the api's `verify` fails as the command does.
FOUT=$(echo '{"mode": "full", "source": "'"$TMP"'/vacuous.blz"}' | "$BLITZC" api)
jq -e '.success == true' <<< "$FOUT" > /dev/null || fail "api full should build past a vacuous clause: $FOUT"
jq -e '[.certificate.contracts[] | select(.status == "vacuous")] | length == 6' <<< "$FOUT" > /dev/null || fail "the certificate does not record 6 vacuous clauses: $FOUT"
jq -e --arg f "$TMP/vacuous.blz" '[.certificate.contracts[] | select(.fn == "same")] == [{"fn":"same","clause":"ensure","predicate":"result == result","status":"vacuous","line":3,"file":$f}]' <<< "$FOUT" > /dev/null || fail "the tautology row is not {ensure, result == result, vacuous, line 3}: $FOUT"
# The prelude's own clauses are in the certificate too; the program's rows are
# the ones under its file.
jq -e --arg f "$TMP/vacuous.blz" '[.certificate.contracts[] | select(.file == $f and .status == "proven")] | length == 0' <<< "$FOUT" > /dev/null || fail "a vacuous clause counted as proven: $FOUT"
jq -e '[.certificate.contracts[] | select(.fn == "never" and .clause == "ensure") | .status] == ["runtime"]' <<< "$FOUT" > /dev/null || fail "the ensure under contradictory requires is a runtime check: $FOUT"
VOUT=$(echo '{"mode": "verify", "source": "'"$TMP"'/vacuous.blz"}' | "$BLITZC" api)
jq -e '.success == false and .phase == "verify" and ([.errors[] | select(.code == "E_CONTRACT_VACUOUS")] | length == 6)' <<< "$VOUT" > /dev/null || fail "api verify did not fail with the 6 errors: $VOUT"

# 6. Not vacuous: a clause the prover proves FROM a hypothesis about the body
#    — the body's own write (`withdraw`), or an input the body rewrites
#    (`bump`) — stays C001. And the two shapes the engine proved unsoundly are
#    runtime checks: `n > 0` and `n != 0` do not follow from `n >= 0` at n = 0.
cat > sound.blz <<'BLZ'
// contracts the prover proves from a hypothesis are not vacuous
struct Account
    balance: i64
end

fn withdraw(acc: *Account, amount: i64) -> i64
    require amount > 0
    require acc.balance >= amount
    ensure acc.balance >= 0
    acc.balance = acc.balance - amount
    return acc.balance
end

fn bump(n: i64) -> i64
    require n > 0
    ensure n > 0
    n = n + 1
    return n
end

fn gt_from_ge(n: i64) -> i64
    require n >= 0
    ensure n > 0
    return n
end

fn ne_from_ge(n: i64) -> i64
    require n >= 0
    ensure n != 0
    return n
end

fn ne_from_gt(n: i64) -> i64
    require n > 0
    ensure n * 2 != 0
    n = n * 2
    return n
end

fn main()
    mut a: Account = Account { balance: 10 }
    println(withdraw(&a, 3))
end
BLZ
OUT6=$("$BLITZC" verify sound.blz 2>&1) || fail "sound.blz must verify: $OUT6"
grep -q "E_CONTRACT_VACUOUS" <<< "$OUT6" && fail "a clause proved from a hypothesis was called vacuous: $OUT6"
grep -q "^C001: Proven: ensure acc.balance >= 0 in 'withdraw' \[symbolic\]" <<< "$OUT6" || fail "withdraw's ensure is proven from its body: $OUT6"
grep -q "^C001: Proven: ensure n > 0 in 'bump' \[symbolic\]" <<< "$OUT6" || fail "bump's ensure is proven from its write: $OUT6"
grep -q "^C002: Runtime check: ensure n > 0 in 'gt_from_ge'" <<< "$OUT6" || fail "n > 0 must not be proven from n >= 0: $OUT6"
grep -q "^C002: Runtime check: ensure n != 0 in 'ne_from_ge'" <<< "$OUT6" || fail "n != 0 must not be proven from n >= 0: $OUT6"
# ne_from_gt's exit value is 4 * old(n) >= 4: a whole multiple of the require,
# which the engine proves (CV_scaled_proves) from the body's write, so it is
# C001 and still not vacuous.
grep -q "^C001: Proven: ensure n \* 2 != 0 in 'ne_from_gt' \[symbolic\]" <<< "$OUT6" || fail "a clause on a value the body writes is proven from the write, not vacuous: $OUT6"
# Every clause is counted once, in its bucket: the six requires are the
# callers' to meet, and main's one call meets withdraw's two at that call —
# `3 > 0` by arithmetic, `a.balance >= 3` checked when it runs (#685).
grep -q "^OK: sound.blz verified: 0 state machines, 0 compositions, 11 contract clauses (3 proven, 2 checked at runtime, 6 caller-enforced), 2 call-site obligations (1 proven, 1 checked at runtime), no lifetime errors$" <<< "$OUT6" || fail "no OK verdict with the expected counts: $OUT6"

echo "PASS: api_test_contract_vacuous"
exit 0
