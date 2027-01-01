#!/usr/bin/env bash
# V004 product exploration must stay LINEAR in explored states.
#
# The BFS answers "have I seen this joint state?" through a hash set, and the
# hash set answers "should I rehash?" through a maintained counter. Either one
# regressing to a scan makes the pass quadratic, which does not fail any
# assertion — it just moves the practical ceiling down by two or three orders
# of magnitude, silently. So the gate is wall-clock over a space big enough
# that a quadratic pass cannot finish inside the budget.
#
# Fixture: 4 machines x 31 states = 923 521 reachable joint states, explored
# exhaustively (the limit is set above the product, so a V004-PARTIAL notice
# would mean the exploration stopped early and the timing proves nothing).
#
# Measured on the dev machine: 0.62 s linear, versus ~25 min at the quadratic
# behaviour this replaced (200 000 states took 70 s, growing 4.2x per
# doubling). The 30 s budget therefore sits ~48x above the linear cost and far
# below the quadratic one — wide enough that a slow or loaded machine does not
# flake, narrow enough that a return to scanning cannot pass.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="$1"

MACHINES=4
STATES=30            # + Off terminal => 31 per machine
PRODUCT=923521       # (STATES + 1) ^ MACHINES
BUDGET=30

FIX=$(mktemp "${TMPDIR:-/tmp}/blitz_verify_scale_XXXXXX.blz")
trap 'rm -f "$FIX"' EXIT

{
    for m in $(seq 0 $((MACHINES - 1))); do
        echo "machine M${m}"
        for i in $(seq 0 $((STATES - 1))); do echo "    state S${i}"; done
        echo "    state Off terminal"
        for i in $(seq 0 $((STATES - 1))); do
            echo "    on step${m}_${i}: S${i} -> S$(( (i + 1) % STATES ))"
        done
        srcs="S0"
        for i in $(seq 1 $((STATES - 1))); do srcs="${srcs} | S${i}"; done
        echo "    on shutdown${m}: ${srcs} -> Off"
        echo "end"
        echo
    done
    params="m0: M0"
    for m in $(seq 1 $((MACHINES - 1))); do params="${params}, m${m}: M${m}"; done
    echo "compose Scale(${params})"
    # Always true (one machine is never in two states at once), so the BFS has
    # to exhaust the reachable space instead of short-circuiting on a
    # counter-example. That is the point: this measures full exploration.
    echo "    invariant not (m0.S0 and m0.S1)"
    echo "end"
} > "$FIX"

# `timeout` is the enforcement, not just a guard: a quadratic pass over this
# space runs for tens of minutes, so a budget checked only AFTER the run would
# hang the suite instead of failing it.
# `|| RC=$?`, not `if ! ...`: the `!` inverts the status the branch would read,
# so the failure path would report the exit code as 0 and never recognise 124.
START=$SECONDS
RC=0
OUT=$(timeout "${BUDGET}s" "$BLITZC" verify "$FIX" --verify-limit=$((PRODUCT + 10)) 2>&1) || RC=$?
if [ "$RC" -ne 0 ]; then
    if [ "$RC" -eq 124 ]; then
        echo "FAIL: ${PRODUCT} joint states did not verify within ${BUDGET}s."
        echo "      The product BFS has gone super-linear again — check that the"
        echo "      visited set is a HashSet and that HashMap_insert reads its"
        echo "      maintained occupancy counter instead of scanning the slots."
    else
        echo "FAIL: verify exited ${RC} on a satisfiable compose"; echo "$OUT"
    fi
    exit 1
fi
ELAPSED=$((SECONDS - START))

grep -q "V004-PARTIAL" <<< "$OUT" && {
    echo "FAIL: exploration stopped early — the timing below proves nothing"
    echo "$OUT"; exit 1;
}
# Nothing but the verdict line: no diagnostic, and the composition fully explored.
[ "$(wc -l <<< "$OUT")" -eq 1 ] && grep -qE '^OK: .* verified: [0-9]+ state machines, 1 composition, ' <<< "$OUT" || {
    echo "FAIL: expected only the verdict line, got:"; echo "$OUT"; exit 1; }

if [ "$ELAPSED" -gt "$BUDGET" ]; then
    echo "FAIL: ${PRODUCT} joint states took ${ELAPSED}s, over the ${BUDGET}s budget."
    exit 1
fi

exit 0
