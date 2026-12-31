#!/bin/bash
# Registers this container as an ephemeral runner, runs one job, exits.
#
# The registration token is read from stdin, never from the environment: a
# job can read /proc/1/environ (the container's init runs as the same user),
# and a job that held the token could register a runner of its own and be
# handed other jobs — the merge train's `land`, which holds the deploy key,
# among them. It is used by config.sh before any job exists, and is not kept.
set -euo pipefail
: "${RUNNER_URL:?}" "${RUNNER_NAME:?}" "${RUNNER_LABELS:?}"
IFS= read -r token || true
[ -n "$token" ] || { echo "no registration token on stdin" >&2; exit 2; }

./config.sh --unattended --ephemeral --replace \
    --url "$RUNNER_URL" --token "$token" \
    --name "$RUNNER_NAME" --labels "$RUNNER_LABELS" --work _work >/dev/null
unset token
echo "registered $RUNNER_NAME ($RUNNER_LABELS) — waiting for one job"
exec ./run.sh </dev/null
