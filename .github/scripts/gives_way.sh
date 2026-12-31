#!/usr/bin/env bash
# gives_way.sh — whether a scheduled run gives the machine to the merge train.
#
# The machine has one runner, and an hour of it is an hour without a merge
# train. So a scheduled run ends when a pull request is labelled `merge-ready`,
# or a release waits for the runner: three times at the most, and the fourth
# runs to its end all the same, or a queue that is never empty would leave
# master unmeasured. It asks before it begins and, where its work is long, every
# few minutes while it works: a pull request that is labelled five minutes after
# the start waited an hour for the nightly units, and hours for the ablation.
#
#   gives_way.sh <workflow.yml> "<step>"
#       tonight's run: prints `answer=busy` or `answer=yes`.
#   gives_way.sh <workflow.yml> "<step>" week <same|drawn>
#       a run of a week's measurement, scheduled on some days in a row: also
#       `answer=done`, where this week's run has measured, or failed once it had
#       its compiler (it has said so, and is not made again by itself), or, for
#       `same`, where the last one measured this very commit. A `drawn`
#       measurement asks other programs each week, so it is made again.
#   gives_way.sh <workflow.yml> "<step>" while <command...>
#       runs the command and gives its exit. Where it has to give way, the
#       command is stopped with every process it started (whole_tree.py), this
#       ends with 75, and the later steps of the job read `yes` in
#       $GAVE_WAY of their environment. A 75 of the command's own is refused by
#       name, and is a 70 here: a step reads 75 as a run that measured nothing.
#   gives_way.sh --self-test     the rule, on made-up runs
#
# A run that gave way is green, and so is one that had nothing to do, so a run is
# read by the names of its steps: <step> ran to its end in one that did its work,
# and in no other, and $GAVE_WAY_STEP in one that gave way. The runs that count
# are those since the last that did its work. A run with neither had nothing to
# do, or failed and said so: it does not count, and ends no count.
#
# Only a scheduled run gives way. Asked for by hand, it measures. Why is said on
# stderr. Where GitHub refuses a question before the work, this fails, and the run
# reports it; one that is asked while the work goes on stops nothing.
set -euo pipefail

GAVE_WAY_STEP="Gave way to the merge train"  # the name each workflow gives that step
BUILT_STEP="Build master's compiler"         # and the one that takes the machine for the run
NIGHTS=3
EVERY=300                       # seconds between two questions while the work goes on
WEEK=$((7 * 86400 / 2))         # a week's days end three days after they begin, and the next begin seven after

# A workflow hands its token as WAY_TOKEN where the work is not to have one (work).
if [ -n "${WAY_TOKEN:-}" ]; then export GH_TOKEN=$WAY_TOKEN; fi

# The runs, newest first, each as its id, its commit and the second it was made; and one
# run's steps that succeeded.
runs_of() {
    gh run list --workflow "$1" --branch master --status completed --limit 30 --json databaseId,headSha,createdAt \
        --jq '.[] | [.databaseId, .headSha, (.createdAt | fromdate)] | @tsv'
}
steps_of() {
    gh api "repos/$GITHUB_REPOSITORY/actions/runs/$1/jobs" --jq '.jobs[].steps[] | select(.conclusion == "success") | .name'
}
# What waits for the runner, in words; nothing for nothing.
waits() {
    local n
    n=$(gh pr list --state open --label merge-ready --limit 1 --json number --jq '.[0].number // empty') || return 1
    if [ -n "$n" ]; then echo "a pull request (#$n) is ready to merge"; return 0; fi
    n=$(gh run list --workflow release.yml --status queued --limit 1 --json databaseId --jq '.[0].databaseId // empty') || return 1
    if [ -n "$n" ]; then echo "a release (run $n) waits"; fi
}

# How many runs gave way since the last that did its work, $NIGHTS at the most.
given() {  # <workflow.yml> <step>
    local id steps n=0 runs
    runs=$(runs_of "$1") || return 1
    while read -r id _; do
        [ -n "$id" ] && [ "$id" != "${GITHUB_RUN_ID:-}" ] || continue
        steps=$(steps_of "$id") || return 1
        if grep -qxF "$2" <<< "$steps"; then break; fi
        if grep -qxF "$GAVE_WAY_STEP" <<< "$steps"; then n=$((n + 1)); fi
        [ "$n" -lt "$NIGHTS" ] || break
    done <<< "$runs"
    echo "$n"
}

decide() {  # <workflow.yml> <step>
    local why n
    if [ "${GITHUB_EVENT_NAME:-schedule}" != schedule ]; then echo "asked for by hand" >&2; echo "answer=yes"; return 0; fi
    why=$(waits) || return 1
    if [ -z "$why" ]; then echo "no pull request is ready to merge" >&2; echo "answer=yes"; return 0; fi
    n=$(given "$1" "$2") || return 1
    if [ "$n" -lt "$NIGHTS" ]; then
        echo "$why: run $((n + 1)) of $NIGHTS given away" >&2
        echo "answer=busy"
    else
        echo "$why, and $NIGHTS runs were given away: this one runs" >&2
        echo "answer=yes"
    fi
}

decide_week() {  # <workflow.yml> <step> <same|drawn> <the commit> <the second it is>
    local id sha made steps runs
    if [ "${GITHUB_EVENT_NAME:-schedule}" != schedule ]; then echo "asked for by hand" >&2; echo "answer=yes"; return 0; fi
    runs=$(runs_of "$1") || return 1
    while read -r id sha made; do
        [ -n "$id" ] && [ "$id" != "${GITHUB_RUN_ID:-}" ] || continue
        steps=$(steps_of "$id") || return 1
        if grep -qxF "$2" <<< "$steps"; then
            if [ $(($5 - made)) -lt "$WEEK" ]; then echo "run $id measured this week" >&2; echo "answer=done"; return 0; fi
            if [ "$3" = same ] && [ "$sha" = "$4" ]; then echo "master has not moved since run $id measured it" >&2; echo "answer=done"; return 0; fi
            break
        fi
        if [ $(($5 - made)) -lt "$WEEK" ] && grep -qxF "$BUILT_STEP" <<< "$steps" && ! grep -qxF "$GAVE_WAY_STEP" <<< "$steps"; then
            echo "run $id of this week failed, and said so: nothing was measured, and a run asked for by hand measures" >&2; echo "answer=done"; return 0
        fi
    done <<< "$runs"
    decide "$1" "$2"
}

work() {  # <workflow.yml> <step> <command...>
    local here rc=0 n
    local -a run=("${@:3}")
    here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
    # shellcheck disable=SC2016  # it is the inner shell's to expand
    run=(bash -c '"$@" || { rc=$?; [ "$rc" -eq 75 ] || exit "$rc"
        echo "✗ gives_way: $1 ended with 75 by itself, which is how a run that was stopped ends: give it another exit" >&2; exit 70; }' work "${run[@]}")
    if [ -n "${WAY_TOKEN:-}" ]; then run=(env -u WAY_TOKEN -u GH_TOKEN "${run[@]}"); fi
    if [ "${GITHUB_EVENT_NAME:-schedule}" != schedule ]; then "${run[@]}"; return; fi
    n=$(given "$1" "$2") || { echo "GitHub refused the question of how many runs were given away: this one runs to its end" >&2; "${run[@]}"; return; }
    if [ "$n" -ge "$NIGHTS" ]; then echo "$NIGHTS runs were given away: this one runs to its end, whatever waits" >&2; "${run[@]}"; return; fi
    python3 "$here/whole_tree.py" --every "$EVERY" --until "bash $(printf %q "$here/${BASH_SOURCE[0]##*/}") --waits" -- "${run[@]}" || rc=$?
    if [ "$rc" -eq 75 ]; then
        echo "run $((n + 1)) of $NIGHTS given away: the work was stopped, and measured nothing" >&2
        echo "GAVE_WAY=yes" >> "${GITHUB_ENV:-/dev/null}"
    fi
    return "$rc"
}

self_test() {
    local bad=0 nights ready want got i now=1000000 day=86400 kind sha
    waits() { [ -z "$ready" ] || echo "a pull request (#$ready) is ready to merge"; }
    # A letter for each run, newest first, a day apart: w it did its work, g it gave way, f it
    # failed with its compiler built, . none of these. Every run is of the commit `old`.
    runs_of() { for ((i = 1; i <= ${#nights}; i++)); do echo "$i old $((now - i * day))"; done; }
    steps_of() {
        case "${nights:$1-1:1}" in
            w) printf '%s\nWork\n' "$BUILT_STEP" ;; g) printf '%s\n%s\n' "$BUILT_STEP" "$GAVE_WAY_STEP" ;; f) echo "$BUILT_STEP" ;; *) echo 'Set up job' ;;
        esac
    }
    export GITHUB_EVENT_NAME=schedule
    while read -r nights ready want; do
        [ "$ready" != - ] || ready=""
        got=$(GITHUB_RUN_ID=0 decide x.yml Work 2> /dev/null)
        [ "$got" = "answer=$want" ] || { echo "✗ gives_way self-test: nights $nights (newest first), ready '$ready': $got, not $want"; bad=1; }
    done <<'NIGHTS'
w 7 busy
gw 7 busy
ggw 7 busy
gggw 7 yes
wggg 7 busy
g.g.gw 7 yes
g..gw 7 busy
... 7 busy
gggg 7 yes
gggw - yes
w - yes
NIGHTS
    while read -r nights ready kind sha want; do
        [ "$ready" != - ] || ready=""; [ "$nights" != - ] || nights=""
        got=$(GITHUB_RUN_ID=0 decide_week x.yml Work "$kind" "$sha" "$now" 2> /dev/null)
        [ "$got" = "answer=$want" ] || { echo "✗ gives_way self-test: a week's $kind run on '$sha' after $nights (newest first), ready '$ready': $got, not $want"; bad=1; }
    done <<'WEEKS'
- - same new yes
- 7 same new busy
w 7 same new done
gw - drawn new done
g - same new yes
ggg 7 same new yes
gggg 7 same new yes
f - same new done
.f 7 same new done
gf 7 same new done
....w - same new yes
....w - same old done
....w - drawn old yes
....f - same old yes
....w 7 same new busy
WEEKS
    # The run that asks is in the list only where GitHub is quick: not a night.
    nights=gggw ready=7
    got=$(GITHUB_RUN_ID=1 decide x.yml Work 2> /dev/null)
    [ "$got" = answer=busy ] || { echo "✗ gives_way self-test: the run that asks counts itself"; bad=1; }
    # Asked for by hand, it waits for nobody.
    got=$(GITHUB_EVENT_NAME=workflow_dispatch decide x.yml Work 2> /dev/null; GITHUB_EVENT_NAME=workflow_dispatch decide_week x.yml Work same old "$now" 2> /dev/null)
    [ "$got" = $'answer=yes\nanswer=yes' ] || { echo "✗ gives_way self-test: a run asked for by hand gives way: $got"; bad=1; }
    # A question refused is no answer.
    for i in runs_of steps_of waits; do
        got=$(eval "$i() { return 1; }"; decide x.yml Work 2> /dev/null) && { echo "✗ gives_way self-test: GitHub refuses $i, and the answer is '$got'"; bad=1; }
    done
    self_test_work || bad=1
    [ "$bad" = 0 ] && echo "✓ gives_way self-test: three runs at the most since the last that did its work, none with nothing waiting, and none asked for by hand; a week measured once; and work that gives way is stopped whole and says so"
    return "$bad"
}

# The work itself, by a copy of this script that asks five times a second, and a `gh` whose runs
# are $NIGHTS_ARE and whose queue is the file $QUEUE_IS.
self_test_work() {
    local bad=0 d here nights queue event want env got rc
    here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
    python3 "$here/whole_tree.py" --self-test || bad=1
    d=$SCRATCH
    sed 's/^EVERY=300 .*/EVERY=0.2/' "$here/gives_way.sh" > "$d/gives_way.sh"; cp "$here/whole_tree.py" "$d/"; mkdir "$d/bin"
    cat > "$d/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
    "pr list"*) [ "$QUEUE_IS" != refused ] && [ "$GH_TOKEN" = secret ] || exit 1; echo "$QUEUE_IS" ;;
    "run list --workflow release.yml"*) ;;
    "run list"*) [ "$NIGHTS_ARE" != refused ] || exit 1; for ((i = 1; i <= ${#NIGHTS_ARE}; i++)); do echo "$i s 0"; done ;;
    "api repos/"*) n=${2#*/runs/}; [ "${NIGHTS_ARE:${n%/jobs}-1:1}" = g ] && echo "Gave way to the merge train" || echo Work ;;
esac
GH
    chmod +x "$d/bin/gh"
    while read -r nights queue event want env; do
        [ "$queue" != - ] || queue=""; [ "$env" != - ] || env=""
        rc=0; : > "$d/env"
        got=$(PATH="$d/bin:$PATH" GITHUB_REPOSITORY=o/r GITHUB_EVENT_NAME=$event GITHUB_ENV="$d/env" NIGHTS_ARE=$nights QUEUE_IS=$queue WAY_TOKEN=secret \
            bash "$d/gives_way.sh" x.yml Work while bash -c 'echo "begun${GH_TOKEN:-}${WAY_TOKEN:-}"; sleep 1; echo ended; exit 3' 2>/dev/null) || rc=$?
        { [ "$rc" = "$want" ] && grep -qx begun <<< "$got" && [ "$(cat "$d/env")" = "$env" ] && [ "$(grep -c ended <<< "$got")" = "$([ "$want" = 3 ] && echo 1 || echo 0)" ]; } \
            || { echo "✗ gives_way self-test: work after $nights with '$queue' waiting ($event) ends with $rc, saying '$got' and '$(cat "$d/env")': want $want and '$env'"; bad=1; }
    done <<'WORK'
gw - schedule 3 -
gw 7 schedule 75 GAVE_WAY=yes
gggw 7 schedule 3 -
gw refused schedule 3 -
refused 7 schedule 3 -
gw 7 workflow_dispatch 3 -
WORK
    # Work that ends with 75 by itself, stopped by nobody, on each way through.
    while read -r nights queue event; do
        rc=0; : > "$d/env"
        got=$(PATH="$d/bin:$PATH" GITHUB_REPOSITORY=o/r GITHUB_EVENT_NAME=$event GITHUB_ENV="$d/env" NIGHTS_ARE=$nights QUEUE_IS=${queue#-} WAY_TOKEN=secret \
            bash "$d/gives_way.sh" x.yml Work while bash -c 'exit 75' 2>&1) || rc=$?
        { [ "$rc" = 70 ] && [ ! -s "$d/env" ] && grep -q 'bash ended with 75 by itself' <<< "$got"; } \
            || { echo "✗ gives_way self-test: work that ends with 75 by itself after $nights ($event) reads as $rc, '$(cat "$d/env")': $got"; bad=1; }
    done <<'OWN'
gw - schedule
gggw 7 schedule
refused 7 schedule
gw 7 workflow_dispatch
OWN
    return "$bad"
}

usage='usage: gives_way.sh <workflow.yml> "<step>" [week <same|drawn> | while <command...>] | --self-test'
if [ "${1:-}" = --self-test ]; then
    SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/gives_way.XXXXXX")
    trap 'rm -rf "$SCRATCH"' EXIT
fi
case "${1:-}:${3:-}" in
    --self-test:) self_test ;;
    # What waits, asked while the work goes on. No answer is not a train that waits: the work goes on.
    --waits:) why=$(waits) || { echo "GitHub refused the question of what waits; the work goes on" >&2; exit 1; }
              [ -n "$why" ] || exit 1
              echo "$why: the work is stopped" >&2 ;;
    ?*:) decide "$1" "${2:?$usage}" ;;
    ?*:week) decide_week "$1" "$2" "${4:?$usage}" "$(git rev-parse HEAD)" "$(date +%s)" ;;
    ?*:while) [ $# -gt 3 ] || { echo "$usage" >&2; exit 2; }; work "$1" "$2" "${@:4}" ;;
    *) echo "$usage" >&2; exit 2 ;;
esac
