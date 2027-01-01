#!/usr/bin/env bash
# No clause that `verify` calls proven is broken by a run (tools/contract_runs.py): 105 functions
# written to break one, and drawn ones over objects with several names and over numbers, each run
# on every input it has.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="${1:?usage: api_test_contract_runs.sh <blitzc>}"
unset BLITZ_VERIFY_STRICT
exec python3 "$REPO/tools/contract_runs.py" "$BLITZC" "${@:2}"
