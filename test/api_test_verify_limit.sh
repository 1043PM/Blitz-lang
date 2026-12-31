#!/usr/bin/env bash
# A composition explored only up to --verify-limit is V004-PARTIAL, and a
# partial exploration is not a proof (#33): the verdict commands fail on it —
# `blz verify` (text and --json), the api `verify` mode, and every compilation
# under BLITZ_VERIFY_STRICT=1, which `blz check` and `blz rosetta` set — while a
# build (`blz run`, `blz test`) warns on stderr and carries on. Every report
# names the composition, the limit reached and the states explored; raising the
# limit is what makes it pass; and nothing saved turns a partial into
# a pass. Early violations still win over the limit.
# EVIDENCE(readme-machine-refused): past the limit `verify` fails and a build warns
set -euo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="$1"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
# The suite may itself run under `blz check`'s strict setting; each case below
# states the setting it is about.
unset BLITZ_VERIFY_STRICT
fail() { echo "FAIL: $*"; exit 1; }
cd "$REPO"

# 1. Tiny limit on a guard-passing compose → partial, and `verify` FAILS on it,
#    naming the composition, the limit, the states explored and the limit that
#    finishes it (the product of the state counts: 2 x 2).
# EVIDENCE(machines-partial-fails): verify, verify --json and the api verify mode fail on a partial
if OUT=$("$BLITZC" verify test/test_compose_pass.blz --verify-limit=2 2>&1); then
    fail "verify must exit non-zero on a partial exploration"; fi
# EVIDENCE(machines-v004-partial): a stopped exploration is V004-PARTIAL, not verified; 50000 by default
grep -q "^V004-PARTIAL: composition 'AB' is not verified" <<< "$OUT" || fail "no V004-PARTIAL error: $OUT"
# EVIDENCE(machines-partial-message): the message names composition, limit, states explored and the product that finishes
grep -q "stopped at --verify-limit=2 after 2 states explored" <<< "$OUT" || fail "the limit and the states explored are not named: $OUT"
grep -q -- "--verify-limit=4 (the product of its machines' state counts)" <<< "$OUT" || fail "no limit that finishes it: $OUT"
grep -q "^OK:" <<< "$OUT" && fail "a failed verification printed the OK verdict: $OUT"
grep -q "^warning:" <<< "$OUT" && fail "verify reported the partial as a warning: $OUT"

# 2. The same under --json: success false, the error coded V004-PARTIAL, and the
#    composition row carries result, verify_limit and states_explored.
if JOUT=$("$BLITZC" verify test/test_compose_pass.blz --verify-limit=2 --json 2>/dev/null); then
    fail "verify --json must exit non-zero on a partial exploration"; fi
# EVIDENCE(machines-partial-json): the JSON row carries result, states_explored, theoretical_max, verify_limit
jq -e '.success == false and .phase == "verify"' <<< "$JOUT" > /dev/null || fail "not a failure document: $JOUT"
jq -e '[.errors[] | select(.code == "V004-PARTIAL")] | length == 1' <<< "$JOUT" > /dev/null || fail "no V004-PARTIAL error entry: $JOUT"
jq -e '.verification.compositions[0] | .name == "AB" and .result == "partial" and .verify_limit == 2 and .states_explored == 2 and .theoretical_max == 4' \
    <<< "$JOUT" > /dev/null || fail "the composition row does not carry partial/verify_limit/states_explored: $JOUT"

# 3. Raising the limit is what makes it pass: the limit the message named.
OUT3=$("$BLITZC" verify test/test_compose_pass.blz --verify-limit=4 2>&1) || fail "--verify-limit=4 should finish the proof: $OUT3"
grep -q "^OK: test/test_compose_pass.blz verified: 2 state machines, 1 composition, " <<< "$OUT3" || fail "no OK verdict at --verify-limit=4: $OUT3"
JOUT3=$("$BLITZC" verify test/test_compose_pass.blz --verify-limit=4 --json) || fail "verify --json at --verify-limit=4 failed"
jq -e '.success == true and .certificate.verification.compositions[0].result == "pass" and .certificate.verification.compositions[0].verify_limit == 4' \
    <<< "$JOUT3" > /dev/null || fail "the certificate does not record the pass and its limit: $JOUT3"

# 4. Default limit on the bad compose → V004 violation (the limit never hides a
#    violation the exploration reaches).
if OUT4=$("$BLITZC" verify "test/api_inputs/compose.blz" 2>&1); then fail "bad compose at default limit should exit non-zero"; fi
grep -q "^V004: Invariant violated" <<< "$OUT4" || fail "expected V004 violation header: $OUT4"
grep -q "V004-PARTIAL" <<< "$OUT4" && fail "a real violation must not be reported as partial: $OUT4"

# 5. Tiny limit on the bad compose → the exploration stops before the violation:
#    partial, a failure, and never a fabricated counterexample.
if OUT5=$("$BLITZC" verify "test/api_inputs/compose.blz" --verify-limit=2 2>&1); then
    fail "bad compose at --verify-limit=2 must not pass"; fi
# EVIDENCE(machines-partial-unsound): at limit 2 no violation is found in a composition that has one
grep -q "^V004-PARTIAL" <<< "$OUT5" || fail "expected V004-PARTIAL at limit=2: $OUT5"
grep -q "^V004: Invariant" <<< "$OUT5" && fail "limit=2 must not surface a fake violation: $OUT5"

# 6. A composition past the DEFAULT limit (9^5 = 59,049 joint states): partial at
#    the default, and the limit the message names finishes it — here into the
#    violation the unexplored part was hiding.
BIG=rosetta/009_compose/rejects/proof_unfinished_at_limit_bad.blz
if OUT6=$("$BLITZC" verify "$BIG" 2>&1); then fail "a 59,049-state composition passed at the default limit"; fi
grep -q "stopped at --verify-limit=50000 after 50000 states explored" <<< "$OUT6" || fail "default-limit partial not reported: $OUT6"
if OUT6B=$("$BLITZC" verify "$BIG" --verify-limit=59049 2>&1); then fail "the full exploration should find the violation"; fi
grep -q "^V004: Invariant violated in composition 'Combination'" <<< "$OUT6B" || fail "the full exploration did not report V004: $OUT6B"

# 7. Generous limit on a guarded Door×Lock → exactly its verdict line.
OUT7=$("$BLITZC" verify test/test_compose_guard.blz --verify-limit=100000 2>&1) || fail "guarded compose should exit 0: $OUT7"
[ "$(wc -l <<< "$OUT7")" -eq 1 ] && grep -qE '^OK: test/test_compose_guard\.blz verified: 2 state machines, 1 composition, ' <<< "$OUT7" \
    || fail "guarded compose should print exactly its verdict line: $OUT7"

# 8. A build warns and runs: `blitzc run` (what `blz run` compiles with) exits 0,
#    puts a loud warning naming the composition, the limit and the states
#    explored on stderr — never on stdout — and the program runs.
cat > "$TMP/prog.blz" <<'EOF'
machine A
    state X
    state Y terminal
    on goA: X -> Y
end

machine B
    state P
    state Q terminal
    on goB: P -> Q
end

compose AB(a: A, b: B)
    invariant a.X or a.Y
end

fn main()
    println("PROGRAM_RAN")
end
EOF
COMPILE_OUT=$("$BLITZC" run "$TMP/prog.blz" "$TMP/prog.c" --verify-limit=1 2> "$TMP/compile.err") \
    || fail "a build must not fail on a partial exploration: $(cat "$TMP/compile.err")"
[ -z "$COMPILE_OUT" ] || fail "the build wrote to stdout: $COMPILE_OUT"
# EVIDENCE(machines-partial-warns): run and test warn and go on; with BLITZ_VERIFY_STRICT=1 they fail
grep -q "^warning: V004-PARTIAL: composition 'AB' is not verified: its exploration stopped at --verify-limit=1 after 1 states explored" "$TMP/compile.err" \
    || fail "no warning naming the composition, limit and states: $(cat "$TMP/compile.err")"
grep -q "blz verify. and .blz check. fail on it" "$TMP/compile.err" || fail "the warning does not say the verdict commands fail: $(cat "$TMP/compile.err")"
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/prog.c" -o "$TMP/prog.exe" -O0 -lm -w || fail "gcc failed on the warned build"
[ "$("$TMP/prog.exe")" = "PROGRAM_RAN" ] || fail "the warned build did not run"

# 9. `blz test` is a build too: the test file compiles with the warning and its
#    tests run and pass.
sed 's/^fn main()$/test "the program still runs"/; s/^    println("PROGRAM_RAN")$/    assertTrue(true)?/' "$TMP/prog.blz" > "$TMP/partial_warn_test.blz"
TOUT=$("$REPO/blitz.sh" test "$TMP/partial_warn_test.blz" --verify-limit=1 2> "$TMP/test.err") \
    || fail "blz test failed on a partial exploration: $TOUT $(cat "$TMP/test.err")"
grep -q "^warning: V004-PARTIAL: composition 'AB'" "$TMP/test.err" || fail "blz test printed no warning: $(cat "$TMP/test.err")"
grep -q "ok" <<< "$TOUT" || fail "blz test did not run the test: $TOUT"

# 10. Under BLITZ_VERIFY_STRICT=1 — `blz check`, `blz rosetta` — the same build
#     fails, with the error rather than the warning.
if BLITZ_VERIFY_STRICT=1 "$BLITZC" run "$TMP/prog.blz" "$TMP/prog2.c" --verify-limit=1 > /dev/null 2> "$TMP/strict.err"; then
    fail "a strict build passed a partial exploration"; fi
grep -q "^V004-PARTIAL: composition 'AB' is not verified" "$TMP/strict.err" || fail "strict build: no V004-PARTIAL error: $(cat "$TMP/strict.err")"
grep -q "^warning:" "$TMP/strict.err" && fail "strict build reported a warning instead of an error"

# 11. The api: `verify` mode fails on a partial, `full` (a build) certifies the
#     partial row — and fails too under BLITZ_VERIFY_STRICT=1.
AV=$(printf '{"mode":"verify","source":"%s","verify_limit":1}\n' "$TMP/prog.blz" | "$BLITZC" api)
jq -e '.success == false and .verification.compositions[0].result == "partial" and .verification.compositions[0].verify_limit == 1 and .verification.compositions[0].states_explored == 1' \
    <<< "$AV" > /dev/null || fail "api verify did not fail with the partial row: $AV"
AF=$(cd "$TMP" && printf '{"mode":"full","source":"%s","verify_limit":1}\n' "$TMP/prog.blz" | "$BLITZC" api)
jq -e '.success == true and .certificate.verification.compositions[0].result == "partial" and .certificate.verification.compositions[0].verify_limit == 1' \
    <<< "$AF" > /dev/null || fail "api full did not certify the partial row: $AF"
AS=$(cd "$TMP" && printf '{"mode":"full","source":"%s","verify_limit":1}\n' "$TMP/prog.blz" | BLITZ_VERIFY_STRICT=1 "$BLITZC" api)
jq -e '.success == false and ([.errors[] | select(.code == "V004-PARTIAL")] | length == 1)' <<< "$AS" > /dev/null \
    || fail "api full under BLITZ_VERIFY_STRICT=1 did not fail: $AS"

# 12. A partial is still partial the second time: no run leaves the next one a
#     verdict to read.
mkdir -p "$TMP/again"
for n in first second; do
    if C2=$(cd "$TMP/again" && "$BLITZC" verify "$TMP/prog.blz" --verify-limit=1 --json 2>/dev/null); then
        fail "the $n run passed a partial exploration"; fi
    jq -e '(.verification.state_machines | length == 2) and .verification.compositions[0].result == "partial"' \
        <<< "$C2" > /dev/null || fail "the $n run did not report the partial row: $C2"
done
[ -z "$(ls -A "$TMP/again")" ] || fail "verify left a file in the working directory: $(ls -A "$TMP/again")"

# The violating state of the five-dial lock is the last one reached: 40 steps.
# EVIDENCE(machines-bfs-depth): the full exploration finds V004 after 40 transitions
DEEP="$("$BLITZC" verify "$REPO/rosetta/009_compose/rejects/proof_unfinished_at_limit_bad.blz" --verify-limit=59049 2>&1 || true)"
STEPS=$(grep -oE -- '-->' <<< "$DEEP" | wc -l)
grep -q 'V004:' <<< "$DEEP" && [ "$STEPS" -eq 40 ] || fail "expected V004 after 40 steps, got $STEPS: $DEEP"

exit 0
