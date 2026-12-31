#!/bin/bash
# The host side of the self-hosted runner: one fresh container per job, for
# ever. Each round asks GitHub for a registration token (with this user's
# `gh` login, which never enters the container), starts the runner image with
# the token on its stdin, and waits for the container to run its one job and
# exit. Run by the systemd user unit blitz-runner.service (install.sh).
#
# What the container gets from the host, and nothing else:
#   - the two heavy-run lock files, read-only: a job's compiler build holds
#     one of them (.github/scripts/heavy_slot.sh), so CI and the local gates
#     of ~/.cache/blitz-heavy-run.sh never run more than two at once;
#   - the "CI first" lock file, read-only: a job holds it while it waits for
#     a slot, and blitz-heavy-run.sh takes no slot meanwhile;
#   - a CPU quota and a memory cap of its own (BLITZ_RUNNER_CPUS / _MEMORY);
#   - docker's default seccomp profile with one more personality(2) value
#     (seccomp.json beside this script: `setarch x86_64 -R`, which the
#     dangling-pointer scan runs every input under).
# No host directory is mounted; the job's checkout and build/ live in the
# container and are deleted with it.
set -uo pipefail

REPO=${BLITZ_RUNNER_REPO:-1043PM/Blitz-lang}
NAME=${BLITZ_RUNNER_NAME:-blitz-runner-1}
LABELS=${BLITZ_RUNNER_LABELS:-blitz-local}
IMAGE=${BLITZ_RUNNER_IMAGE:-blitz-runner:2.338.2}
CPUS=${BLITZ_RUNNER_CPUS:-6}
# The memory of the hosted runner the gates' memory budgets were judged on
# (7 GB: "6926 MB available" in its logs), so a fan-out sized from it is the
# same width here.
MEMORY=${BLITZ_RUNNER_MEMORY:-7g}
LOCKS=${BLITZ_HEAVY_LOCK_FILES:-/tmp/claude-1000/blitz-heavy.lock:/tmp/claude-1000/blitz-heavy-2.lock}
FIRST=${BLITZ_HEAVY_FIRST_FILE:-/tmp/claude-1000/blitz-heavy-ci-first.lock}
SECCOMP=${BLITZ_RUNNER_SECCOMP:-$(dirname "$0")/seccomp.json}

stop() { docker rm -f "$NAME" >/dev/null 2>&1; exit 0; }
trap stop TERM INT

while :; do
    mounts=() inside=()
    IFS=: read -r -a files <<<"$LOCKS"
    for i in "${!files[@]}"; do
        # The file must exist before it is bound (docker would create a
        # directory), and is bound afresh each round, so a lock file that was
        # deleted and recreated is the one the container sees.
        : >> "${files[$i]}"
        mounts+=(-v "${files[$i]}:/run/blitz-heavy/$i:ro")
        inside+=("/run/blitz-heavy/$i")
    done
    : >> "$FIRST"
    mounts+=(-v "$FIRST:/run/blitz-heavy/first:ro")
    if ! token=$(gh api -X POST "repos/$REPO/actions/runners/registration-token" --jq .token 2>/dev/null) || [ -z "$token" ]; then
        echo "could not get a registration token; retrying in 60 s" >&2
        sleep 60 & wait $!
        continue
    fi
    docker rm -f "$NAME" >/dev/null 2>&1
    printf '%s\n' "$token" | docker run --rm -i --init --name "$NAME" \
        --cpus "$CPUS" --memory "$MEMORY" --memory-swap "$MEMORY" \
        --shm-size 1g --pids-limit 32768 --security-opt "seccomp=$SECCOMP" \
        -e RUNNER_URL="https://github.com/$REPO" -e RUNNER_NAME="$NAME" -e RUNNER_LABELS="$LABELS" \
        -e BLITZ_HEAVY_LOCKS="$(IFS=:; echo "${inside[*]}")" -e BLITZ_HEAVY_PRIORITY=/run/blitz-heavy/first \
        -e BLITZ_TEST_JOBS="$CPUS" \
        "${mounts[@]}" "$IMAGE" &
    unset token
    wait $! ; rc=$?
    echo "runner container exited ($rc)"
    # A container that failed to register or crashed is not retried in a tight loop.
    [ "$rc" -eq 0 ] || { sleep 30 & wait $!; }
    # Each round runs the loop as installed now: a reinstall takes effect at
    # the next job, without stopping the one running.
    exec "$0"
done
