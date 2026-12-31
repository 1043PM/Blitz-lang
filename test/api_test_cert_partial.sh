#!/usr/bin/env bash
# Phase 57 — verify_limit threads from API request JSON through to the verifier.
# Asserts both forms work: unquoted int and quoted string.
set -euo pipefail
BLITZC="$1"

# Runs in a directory of its own; fixtures are named from the repo, and the
# prelude resolves through BLITZ_HOME.
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
cd "$WORK"
export BLITZ_HOME="$REPO"
# `full` is a build, whose certificate carries a partial row; under `blz
# check`'s BLITZ_VERIFY_STRICT=1 it would fail instead (api_test_verify_limit.sh).
unset BLITZ_VERIFY_STRICT

# Form 1: unquoted int → partial.
OUT=$(echo '{"mode": "full", "source": "'"$REPO"'/test/test_compose_pass.blz", "verify_limit": 1}' | "$BLITZC" api)
echo "$OUT" | jq -e '.success == true' > /dev/null || { echo "FAIL: partial should still be success=true"; echo "$OUT"; exit 1; }
echo "$OUT" | jq -e '.certificate.verification.compositions[0].result == "partial"' > /dev/null || { echo "FAIL: expected result == partial (form 1)"; echo "$OUT"; exit 1; }
echo "$OUT" | jq -e '.certificate.verification.compositions[0].states_explored == 1' > /dev/null || { echo "FAIL: expected states_explored == 1"; exit 1; }
echo "$OUT" | jq -e '.certificate.verification.compositions[0].verify_limit == 1' > /dev/null || { echo "FAIL: expected verify_limit == 1 (the limit the partial row reached)"; exit 1; }

# Form 2: quoted string also works (back-compat with the original extractor).
OUT2=$(echo '{"mode": "full", "source": "'"$REPO"'/test/test_compose_pass.blz", "verify_limit": "1"}' | "$BLITZC" api)
echo "$OUT2" | jq -e '.certificate.verification.compositions[0].result == "partial"' > /dev/null || { echo "FAIL: expected result == partial (form 2)"; exit 1; }

# Form 3: omit field → default 50000 → result is "pass" for the tiny fixture.
OUT3=$(echo '{"mode": "full", "source": "'"$REPO"'/test/test_compose_pass.blz"}' | "$BLITZC" api)
echo "$OUT3" | jq -e '.certificate.verification.compositions[0].result == "pass"' > /dev/null || { echo "FAIL: default limit should produce pass"; exit 1; }

exit 0
