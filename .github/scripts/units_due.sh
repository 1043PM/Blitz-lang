#!/usr/bin/env bash
# units_due.sh <event> — whether tonight's run of nightly-units.yml checks anything.
#
# The machine has one runner, and an hour of it is an hour without a merge train.
# So a scheduled run checks only what is due, and gives way:
#   due    what the check asks about ($ASKED) changed since the last run that
#          checked it and was green, or that run is a week old;
#   busy   a pull request is labelled `merge-ready` (gives_way.sh, beside this
#          one: three nights at the most, and the fourth runs all the same).
# A dispatched run always checks.
#
# A night that checked nothing is green too, so a run is read by the names of its
# steps: $CHECKED ran in one that checked all of it, and in no other.
#
# Prints `answer=yes`, `answer=not-due` or `answer=busy`, and says why on stderr.
set -euo pipefail

CHECKED="Measured"
WEEK=$((7 * 86400 - 3600))  # an hour less: the schedule does not start on the second
ASKED=(blitz.sh 'tools/units*' tools/cflags.sh tools/pch.sh tools/fanout.sh tools/stop_chain.sh 'src/codegen*' src/cg_registries.blz lib
       'test/api_test_units*' .github/workflows/nightly-units.yml .github/scripts/units_due.sh .github/scripts/gives_way.sh)

answer() { echo "$2" >&2; echo "answer=$1"; exit 0; }
[ "$1" = schedule ] || answer yes "asked for by hand"

last="" when=""
while IFS=$'\t' read -r id sha conclusion created; do
    [ "$id" != "${GITHUB_RUN_ID:-}" ] || continue
    steps=$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$id/jobs" --jq '.jobs[].steps[] | select(.conclusion == "success") | .name')
    if [ "$conclusion" = success ] && grep -qxF "$CHECKED" <<< "$steps"; then last="$sha"; when="$created"; break; fi
done < <(gh run list --workflow nightly-units.yml --branch master --status completed --limit 60 \
             --json databaseId,headSha,conclusion,createdAt --jq '.[] | [.databaseId, .headSha, .conclusion, .createdAt] | @tsv')

if [ -z "$last" ]; then why="no run has checked it yet"
elif ! git cat-file -e "$last^{commit}" 2> /dev/null; then why="the last commit checked, ${last::8}, is not here"
elif changed=$(git diff --name-only "$last" HEAD -- "${ASKED[@]}") && [ -n "$changed" ]; then
    why="changed since ${last::8}: $(head -3 <<< "$changed" | paste -sd ' ')"
elif [ $(($(date +%s) - $(date -d "$when" +%s))) -ge $WEEK ]; then why="the last check, of ${last::8}, is a week old"
else answer not-due "nothing it asks about changed since ${last::8}, checked $when"; fi

echo "due: $why" >&2
"$(dirname "$0")/gives_way.sh" nightly-units.yml "Measured"
