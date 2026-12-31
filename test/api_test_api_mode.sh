#!/usr/bin/env bash
# `blitzc api` answers a request only with a mode it implements.
#
# An unlisted mode used to fall through every branch to a bare
# `{"success":true,"phase":"<mode>"}` — after parse, typecheck and the
# verifiers had run — so a misspelled `"verfy"` read to an agent as a served
# request. It is now one E_API_MODE UsageError naming the modes, before any
# phase runs: the controls below show the same source IS served under a real
# mode, and the refusal does not depend on the source at all (a missing file
# is refused for its mode, not reported as unreadable).
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_api_mode.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

cat > ok.blz <<'EOF'
fn main()
    println("hi")
end
EOF

ask() { printf '%s\n' "$1" | "$BLITZC" api 2>/dev/null; }

# Control: every implemented mode is served on this source.
for m in syntax typecheck verify full; do
    OUT="$(ask "{\"mode\": \"$m\", \"source\": \"ok.blz\"}")"
    jq -e '.success == true' <<< "$OUT" >/dev/null 2>&1 \
        || fail "mode '$m' was not served on a valid source" "$OUT"
done

# A mode api does not implement: one document, refused, coded, listing the modes.
for m in verfy bogus Full; do
    OUT="$(ask "{\"mode\": \"$m\", \"source\": \"ok.blz\"}")"
    [ "$(wc -l <<< "$OUT")" -eq 1 ] || fail "mode '$m' did not answer one document" "$OUT"
    jq -e --arg m "$m" '.success == false and .error.type == "UsageError" and .error.code == "E_API_MODE"
        and (.error.message | contains("'"'"'" + $m + "'"'"'"))
        and (.error.message | contains("syntax, typecheck, verify, full, graph_dump, graph_patch"))' \
        <<< "$OUT" >/dev/null 2>&1 || fail "mode '$m' was not refused with E_API_MODE" "$OUT"
done

# Before any phase: the source is never read for a mode that is refused.
OUT="$(ask '{"mode": "verfy", "source": "no_such_file.blz"}')"
jq -e '.error.code == "E_API_MODE"' <<< "$OUT" >/dev/null 2>&1 \
    || fail "a refused mode read its source first" "$OUT"

# The loop keeps serving after a refusal.
OUT="$(printf '%s\n%s\n' '{"mode": "bogus", "source": "ok.blz"}' '{"mode": "syntax", "source": "ok.blz"}' | "$BLITZC" api 2>/dev/null)"
[ "$(wc -l <<< "$OUT")" -eq 2 ] || fail "the api loop did not answer both requests" "$OUT"
jq -e '.success == true' <<< "$(tail -n 1 <<< "$OUT")" >/dev/null 2>&1 \
    || fail "the request after a refused one was not served" "$OUT"

echo "ok: api refuses a mode it does not implement, before any phase"
