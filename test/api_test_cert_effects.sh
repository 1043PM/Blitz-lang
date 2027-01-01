#!/usr/bin/env bash
# Phase 33 positive test: certificate contains correct effects categorization
set -euo pipefail
BLITZC="$1"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export BLITZ_HOME="$SCRIPT_DIR/.."

OUT=$(echo '{"mode": "full", "source": "test/test_performs.blz"}' | "$BLITZC" api 2>/dev/null)

# Must be valid JSON with success=true
echo "$OUT" | jq -e '.success == true' > /dev/null || { echo "FAIL: not success"; exit 1; }

# Certificate must have effects section
echo "$OUT" | jq -e '.certificate.effects' > /dev/null || { echo "FAIL: no effects section"; exit 1; }

# pure_functions must include "add" (explicitly pure in test_performs.blz)
echo "$OUT" | jq -e '.certificate.effects.pure_functions | index("add")' > /dev/null || { echo "FAIL: add not in pure_functions"; exit 1; }

# fs_functions must include "read_file" (performs fs)
echo "$OUT" | jq -e '.certificate.effects.fs_functions | index("read_file")' > /dev/null || { echo "FAIL: read_file not in fs_functions"; exit 1; }

# net_functions must include "fetch_data" (performs fs, net)
echo "$OUT" | jq -e '.certificate.effects.net_functions | index("fetch_data")' > /dev/null || { echo "FAIL: fetch_data not in net_functions"; exit 1; }

# fetch_data should also be in fs_functions (performs fs, net)
echo "$OUT" | jq -e '.certificate.effects.fs_functions | index("fetch_data")' > /dev/null || { echo "FAIL: fetch_data not in fs_functions"; exit 1; }

# Each of io's successors has its own list, and do_everything is in each.
for eff in fs env stdio proc; do
    echo "$OUT" | jq -e --arg k "${eff}_functions" '.certificate.effects[$k] | index("do_everything")' > /dev/null || { echo "FAIL: do_everything not in ${eff}_functions"; exit 1; }
done

# rng_functions must include "do_everything" (performs fs, env, stdio, proc, net, …, rng)
echo "$OUT" | jq -e '.certificate.effects.rng_functions | index("do_everything")' > /dev/null || { echo "FAIL: do_everything not in rng_functions"; exit 1; }

# purity_proven must be true (no effect errors)
echo "$OUT" | jq -e '.certificate.effects.purity_proven == true' > /dev/null || { echo "FAIL: purity_proven not true"; exit 1; }

exit 0
