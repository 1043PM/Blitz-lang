#!/usr/bin/env bash
# Phase 33 negative test: capability/effect violations produce errors, NOT certificates
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="$1"

# api_inputs/cap_path.blz: writes to disallowed path — must fail with no certificate
OUT1=$(echo '{"mode": "full", "source": "test/api_inputs/cap_path.blz"}' | "$BLITZC" api 2>/dev/null)
echo "$OUT1" | jq -e '.success == false' > /dev/null || { echo "FAIL: cap_path_bad should fail"; exit 1; }
echo "$OUT1" | jq -e '.certificate == null or .certificate == {}' > /dev/null 2>&1 || {
    # If certificate key exists, it should NOT be present on failure
    HAS_CERT=$(echo "$OUT1" | jq 'has("certificate")')
    if [ "$HAS_CERT" = "true" ]; then
        echo "FAIL: cap_path_bad should not have certificate"; exit 1
    fi
}
# Must carry the capability code (E003) in the error message
echo "$OUT1" | jq -e '.errors[0].message | test("E003")' > /dev/null || { echo "FAIL: missing E003 in message"; exit 1; }

# api_inputs/effect.blz: pure function calls effectful — must fail with no certificate
OUT2=$(echo '{"mode": "full", "source": "test/api_inputs/effect.blz"}' | "$BLITZC" api 2>/dev/null)
echo "$OUT2" | jq -e '.success == false' > /dev/null || { echo "FAIL: effect_bad should fail"; exit 1; }
# Must contain effect violation in error message
echo "$OUT2" | jq -e '.errors[0].message | test("performs|effect")' > /dev/null || { echo "FAIL: missing effect error in message"; exit 1; }

# api_inputs/allow.blz: function declares effect not in allow set — must fail
OUT3=$(echo '{"mode": "full", "source": "test/api_inputs/allow.blz"}' | "$BLITZC" api 2>/dev/null)
echo "$OUT3" | jq -e '.success == false' > /dev/null || { echo "FAIL: allow_bad should fail"; exit 1; }
echo "$OUT3" | jq -e '.errors[0].message | test("not allowed by module")' > /dev/null || { echo "FAIL: missing allow error in message"; exit 1; }

exit 0
