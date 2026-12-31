#!/usr/bin/env bash
# Phase 57 — certificate.verification.compositions surfaces compose results
# (name, result, states_explored, theoretical_max, guards_applied,
# invariant_violations) so AI agents can read them without re-running verify.
set -euo pipefail
BLITZC="$1"

# Runs in a directory of its own; fixtures are named from the repo, and the
# prelude resolves through BLITZ_HOME.
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
cd "$WORK"
export BLITZ_HOME="$REPO"

OUT=$(echo '{"mode": "full", "source": "'"$REPO"'/test/test_compose_guard.blz"}' | "$BLITZC" api)

echo "$OUT" | jq -e '.success == true' > /dev/null || { echo "FAIL: not success"; echo "$OUT"; exit 1; }

echo "$OUT" | jq -e '.certificate.verification' > /dev/null || { echo "FAIL: no verification block"; exit 1; }
echo "$OUT" | jq -e '.certificate.verification.compositions | length == 1' > /dev/null || { echo "FAIL: expected 1 composition"; exit 1; }

C='.certificate.verification.compositions[0]'
echo "$OUT" | jq -e "$C.name == \"DoorSystem\"" > /dev/null || { echo "FAIL: name != DoorSystem"; exit 1; }
echo "$OUT" | jq -e "$C.result == \"pass\""    > /dev/null || { echo "FAIL: result != pass"; exit 1; }
echo "$OUT" | jq -e "$C.invariant_violations == 0" > /dev/null || { echo "FAIL: invariant_violations != 0"; exit 1; }
echo "$OUT" | jq -e "$C.states_explored >= 1"  > /dev/null || { echo "FAIL: states_explored not reported"; exit 1; }
echo "$OUT" | jq -e "$C.theoretical_max == 9"  > /dev/null || { echo "FAIL: theoretical_max != 9 (3 Door states × 3 Lock states)"; exit 1; }
echo "$OUT" | jq -e "$C.guards_applied >= 1"   > /dev/null || { echo "FAIL: guards_applied should be > 0 (two guards in fixture)"; exit 1; }

# Both member machines must also appear in state_machines[]
echo "$OUT" | jq -e '.certificate.verification.state_machines | length == 2' > /dev/null || { echo "FAIL: expected 2 state machines"; exit 1; }
echo "$OUT" | jq -e '.certificate.verification.state_machines[] | select(.name == "Door")' > /dev/null || { echo "FAIL: Door not in state_machines"; exit 1; }
echo "$OUT" | jq -e '.certificate.verification.state_machines[] | select(.name == "Lock")' > /dev/null || { echo "FAIL: Lock not in state_machines"; exit 1; }

# metadata is a top-level sibling of certificate
echo "$OUT" | jq -e '.metadata.verify_time_ms >= 0' > /dev/null || { echo "FAIL: metadata.verify_time_ms missing"; exit 1; }

exit 0
