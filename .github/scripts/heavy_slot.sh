# A heavy slot for this job, on a runner that shares its machine.
#
# WHY. A self-hosted runner may run on a machine where other heavy work — a
# local `blz check`, a measurement — runs too, serialised through a few lock
# files so that no more than that many run at once. A CI job that built and
# checked a compiler beside them would run one wider than the machine was
# sized for: the measurements of all of them slow down and the memory caps
# they were given stop adding up.
#
# THE RULE. The runner names its lock files in BLITZ_HEAVY_LOCKS (colon-
# separated; .github/runner/host-loop.sh sets it). A job's heavy work needs a
# compiler, and every compiler a workflow builds is built by blitz_gate.sh or
# by head_compiler.sh (tools/lint_gate_workflows.sh W1, W4) — so those two take
# a slot before they build one, and the job holds it until it ends: what the
# job does with the compiler after the script returns (the benchmarks, the
# ablation, the scan) runs in the same slot. The holder is a process of the
# job, so the slot is released when the job's container exits, whatever the
# job's outcome. Unset — a hosted runner, a local run — this does nothing.
#
# FIRST IN LINE. A lock is not a queue: a local loop that polls the slots as
# often as this one wins as often, so a machine whose local gates run back to
# back could keep a CI job waiting past its timeout — and CI is what every
# pull request waits on. So a waiting job also holds the file the runner
# names in BLITZ_HEAVY_PRIORITY, and the machine's own slot taker
# (~/.cache/blitz-heavy-run.sh on the project's runner) takes no slot while
# that file is locked: the next slot freed is the job's.
#
# Waiting for a slot is part of the job's time, and counts against its
# timeout; the wait is printed, so a job that timed out waiting says so.
#
# Usage: . .github/scripts/heavy_slot.sh; blz_heavy_slot
blz_heavy_slot() {
    [ -n "${BLITZ_HEAVY_LOCKS:-}" ] || return 0
    local held=/tmp/blitz-heavy-slot.held lock waited=0
    if [ -s "$held" ] && kill -0 "$(cut -d' ' -f1 "$held")" 2>/dev/null; then
        return 0   # an earlier step of this job holds one
    fi
    local -a locks
    IFS=: read -r -a locks <<<"$BLITZ_HEAVY_LOCKS"
    local first=${BLITZ_HEAVY_PRIORITY:-}
    if [ -n "$first" ] && exec 196<"$first"; then
        flock 196 || true   # one waiting job at a time; this one is it
    fi
    while :; do
        for lock in "${locks[@]}"; do
            # Read-only: the files belong to the host's user; flock(2) needs
            # only an open descriptor.
            exec 197<"$lock" || continue
            if flock -n 197; then
                # The slot outlives this script: a process holding the same
                # open file, until the job's processes are ended.
                setsid sleep infinity 197<&197 196<&- >/dev/null 2>&1 &
                echo "$! $lock" > "$held"
                exec 197<&- 196<&-
                echo "heavy slot: holding $lock$([ "$waited" -gt 0 ] && echo " after ${waited}s waiting") (the job keeps it to its end)"
                return 0
            fi
            exec 197<&-
        done
        [ "$waited" -gt 0 ] || echo "heavy slot: every slot of this machine is held (${BLITZ_HEAVY_LOCKS}); waiting"
        sleep 5
        waited=$((waited + 5))
        [ $((waited % 300)) -ne 0 ] || echo "heavy slot: still waiting (${waited}s)"
    done
}
