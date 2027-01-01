#!/usr/bin/env bash
# Regression: `api` mode must emit machine-readable `fix` objects with a stable shape.
# Guards the autofix repair-loop contract (action/line/old/new/explanation) that agents
# consume directly from `blitzc api --json`. If this shape silently breaks, the
# whole agent-facing repair loop degrades with no other test noticing.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="$1"

OUT=$(echo '{"mode": "full", "source": "test/api_inputs/pipeline_stress.blz"}' | "$BLITZC" api 2>/dev/null)

# File has intentional errors — must fail typecheck.
echo "$OUT" | jq -e '.success == false' > /dev/null \
    || { echo "FAIL: stress_bad should fail typecheck"; echo "$OUT"; exit 1; }

# Each error names the code it was reported with — the word its message starts
# with — so the loop keys on `code` without parsing prose; the stage is `phase`.
echo "$OUT" | jq -e '.phase == "typecheck" and all(.errors[];
        (.code | length) > 0 and (.code as $c | .message | startswith($c + ":")))' > /dev/null \
    || { echo "FAIL: an error's code is not the code its message reports"; echo "$OUT"; exit 1; }

# At least one error must carry a fix object.
echo "$OUT" | jq -e '[.errors[] | select(has("fix"))] | length > 0' > /dev/null \
    || { echo "FAIL: no error carried a fix object"; echo "$OUT"; exit 1; }

# The first fix object must expose the full stable shape.
FIX=$(echo "$OUT" | jq -c 'first(.errors[] | select(has("fix")) | .fix)')
echo "$FIX" | jq -e 'has("action") and has("line") and has("old") and has("new") and has("explanation")' > /dev/null \
    || { echo "FAIL: fix object missing required fields (action/line/old/new/explanation)"; echo "$FIX"; exit 1; }

# action must be one of the supported mechanical ops.
echo "$FIX" | jq -e '.action | test("^(insert|insert_line|replace)$")' > /dev/null \
    || { echo "FAIL: fix.action not a supported op (insert|insert_line|replace)"; echo "$FIX"; exit 1; }

# line must be a positive integer (1-indexed source line).
echo "$FIX" | jq -e '(.line | type) == "number" and .line > 0' > /dev/null \
    || { echo "FAIL: fix.line not a positive number"; echo "$FIX"; exit 1; }

exit 0
