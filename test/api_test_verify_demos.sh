#!/usr/bin/env bash
# The `blz verify` examples in docs/ai/CLI.md name four demo inputs that live in
# test/ — verify_good.blz, verify_bad.blz, verify_compose.blz and
# verify_compose_bad.blz. None is a test_*.blz, so the runner never ran them, and
# a documented command could stop doing what the page says with nothing failing.
# This runs each command the way the page writes it and holds it to the outcome
# the demo's own header comment states.
#
# Each diagnostic has its own focused `rejects` block (test/test_contract_rejects.blz,
# test/test_compose_rejects.blz); what this pins is the EXAMPLES.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_verify_demos.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
# The page writes the paths relative to the repo root; run where `test/` means
# the same thing, but not IN the repo, whose tree a test does not write.
ln -s "$REPO/test" "$TMP/test"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

# verify <args...>: run `blz verify` as the page writes it; sets OUT and RC.
verify() { OUT="$("$BLITZC" verify "$@" 2>&1)"; RC=$?; }

# "Good state machine — all checks should pass"
verify "test/verify_good.blz"
[ "$RC" -eq 0 ] || fail "verify test/verify_good.blz exited $RC" "$OUT"
grep -qE 'V00[0-9]' <<< "$OUT" && fail "verify test/verify_good.blz reported a verifier code" "$OUT"
# A pass is an answer, not an empty stdout: the last line is the verdict.
LAST="$(tail -n 1 <<< "$OUT")"
grep -qE '^OK: test/verify_good\.blz verified: [0-9]+ state machines?, ' <<< "$LAST" \
    || fail "verify test/verify_good.blz printed no verdict line" "$OUT"

# The same pass under --json is ONE document — the certificate — on stdout, and
# it names every machine the verifier checked, with the file declaring it and
# each check's verdict named for the property that held.
OUT="$("$BLITZC" verify "test/verify_good.blz" --json 2>/dev/null)"; RC=$?
[ "$RC" -eq 0 ] || fail "verify test/verify_good.blz --json exited $RC" "$OUT"
[ "$(wc -l <<< "$OUT")" -eq 1 ] || fail "verify test/verify_good.blz --json is not one document" "$OUT"
jq -e '.success == true and .phase == "verify" and .errors == []
       and (.certificate.verification.state_machines | length) > 0
       and all(.certificate.verification.state_machines[];
               .file == "test/verify_good.blz" and .reachability == true and .deadlock_free == true and .termination == true)' \
    <<< "$OUT" >/dev/null 2>&1 \
    || fail "verify test/verify_good.blz --json is not a passing certificate" "$OUT"

# "Bad state machines — should trigger V001, V002, V003", as a certificate.
verify "test/verify_bad.blz" --json
[ "$RC" -ne 0 ] || fail "verify test/verify_bad.blz --json exited 0" "$OUT"
jq -e '.success == false' <<< "$OUT" >/dev/null 2>&1 \
    || fail "verify test/verify_bad.blz --json is not a failed certificate" "$OUT"
for code in V001 V002 V003; do
    jq -e --arg c "$code" 'any(.errors[]; .code == $c)' <<< "$OUT" >/dev/null 2>&1 \
        || fail "verify test/verify_bad.blz --json did not report $code" "$OUT"
done

# "invariant holds in every reachable product state … exits 0" — exhaustively:
# a V004-PARTIAL notice would mean the limit cut the exploration short.
verify "test/verify_compose.blz" --verify-limit=500000
[ "$RC" -eq 0 ] || fail "verify test/verify_compose.blz exited $RC" "$OUT"
grep -qF 'V004' <<< "$OUT" && fail "verify test/verify_compose.blz reported V004" "$OUT"

# "exits non-zero with V004", with the counter-example that reaches it.
verify "test/verify_compose_bad.blz"
[ "$RC" -ne 0 ] || fail "verify test/verify_compose_bad.blz exited 0" "$OUT"
grep -qE "^V004: Invariant violated in composition 'DoorSystem'; counter-example: " <<< "$OUT" \
    || fail "verify test/verify_compose_bad.blz did not report V004 with a counter-example" "$OUT"

echo "verify demos: the four documented examples do what the page says"
