#!/usr/bin/env bash
# Phase 33 positive test: certificate contains correct capabilities section
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="$1"

OUT=$(echo '{"mode": "full", "source": "test/test_cap_path.blz"}' | "$BLITZC" api 2>/dev/null)

# Must be valid JSON with success=true
echo "$OUT" | jq -e '.success == true' > /dev/null || { echo "FAIL: not success"; exit 1; }

# Certificate must have capabilities section
echo "$OUT" | jq -e '.certificate.capabilities' > /dev/null || { echo "FAIL: no capabilities section"; exit 1; }

# Must have at least one module with allow declaration
echo "$OUT" | jq -e '.certificate.capabilities.modules | length > 0' > /dev/null || { echo "FAIL: no modules in capabilities"; exit 1; }

# The module must have "fs" in allowed_effects (`allow fs path(...)`)
echo "$OUT" | jq -e '.certificate.capabilities.modules[0].allowed_effects | split(",") | index("fs")' > /dev/null || { echo "FAIL: fs not in allowed_effects"; exit 1; }

# Must have path constraint with pattern "build/test_cap_path/*.json"
echo "$OUT" | jq -e '.certificate.capabilities.modules[0].constraints[0].type == "path"' > /dev/null || { echo "FAIL: constraint type not path"; exit 1; }
echo "$OUT" | jq -e '.certificate.capabilities.modules[0].constraints[0].pattern == "build/test_cap_path/*.json"' > /dev/null || { echo "FAIL: constraint pattern wrong"; exit 1; }

# enforcement_status must be "verified"
echo "$OUT" | jq -e '.certificate.capabilities.enforcement_status == "verified"' > /dev/null || { echo "FAIL: enforcement_status not verified"; exit 1; }

# save_user must be in fs_functions (it performs fs within the constrained module)
echo "$OUT" | jq -e '.certificate.effects.fs_functions | index("save_user")' > /dev/null || { echo "FAIL: save_user not in fs_functions"; exit 1; }

# `io` is no effect any more (#165 D4): the certificate lists no io_functions.
echo "$OUT" | jq -e '.certificate.effects | has("io_functions") | not' > /dev/null || { echo "FAIL: the certificate still lists io_functions"; exit 1; }

exit 0
