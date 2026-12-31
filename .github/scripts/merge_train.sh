#!/usr/bin/env bash
#
# The merge train: test the merge of every `merge-ready` pull request ONCE, on
# the combined tree, and land exactly what was tested.
#
# Per-PR CI tests each branch against the master it last saw, so every merge
# makes every other green stale; re-validating each one costs O(N^2) runs. The
# train instead builds  master + PR1 + PR2 + ...  (one --no-ff merge commit per
# pull request, in the order the label was applied), runs the gate
# (.github/scripts/blitz_gate.sh) on that tree, and fast-forwards master to the
# very commit that passed. A red batch is asked for its culprit first: the gate
# says which one step it stopped at (BLITZ_RED_FILE), and that step alone is run
# on the accepted tip and on each pull request on top of it (alone_red). Where the
# tip passes and some of them fail, the rest is gated without those, and each is
# asked again on what the rest leaves. In every
# other case the batch is bisected: halves are tested on top of
# what is already accepted, until each culprit is a single pull request that is
# red on its own on top of a green tip. What lands is always a commit the gate
# passed — never an untested recombination. A step that passes lands nothing.
#
# Each batch is seeded from the C that builds the tip it is merged onto: the
# verified output.c of the batch accepted before it, and for master its own
# verified output.c when a gate recorded one (MASTER_VERIFIED_C), else the
# checkpoint. A seed is only as current as what it was built from, and a pull
# request that lands through an intermediate leaves a master the older seed
# cannot build.
#
# A conflict in a GENERATED file (tools/generated.tsv) is not a conflict. The
# merge resolves it with master's merge driver (tools/regen.sh, pinned with the
# registry before any pull request is merged), and the gate rewrites every
# generated file both sides of a merge in the batch changed — with master's
# generators, on the merged tree, with the compiler the gate's own rebuild
# converged — before any check reads it. The rewrite is one more commit on top
# of the batch, so what lands is still exactly the tree the gate passed. The
# guards judge it against what the batch was merged onto, never against
# themselves; tools/regen.sh says how, guard by guard. A conflict in any other
# file still drops the pull request.
#
# A pull request whose head names an intermediate (a `Bootstrap-via:` trailer,
# see blitz_gate.sh) is gated in a batch of its own, through that intermediate:
# two compilers that each need their own intermediate cannot share one seed. A
# head whose trailer is refused (two of them, an unknown commit, one that is not
# an ancestor of the head) leaves the train with the reason, and spends no gate.
#
# Three jobs of .github/workflows/merge-train.yml run these phases, because they
# hold different trust:
#
#   plan   read-only API. Lists the queue in label order.
#   fetch  + test, in one job that runs pull-request code (`blz check` executes
#          the tree) and holds NO write credential: the clone keeps no token
#          (`fetch` passes a read token on one command line), and nothing the
#          job produces is trusted except the git objects it bundles, which
#          `land` re-verifies against the tested heads.
#   land   holds the write credentials (a deploy key that may update master,
#          and GITHUB_TOKEN for comments, labels and the check run). Never runs
#          pull-request code.
#
# Usage:
#   merge_train.sh plan  <queue.json>               env: [EVENT_PR]
#   merge_train.sh fetch <queue.json>               env: FETCH_TOKEN
#   merge_train.sh test  <queue.json> <out-dir>     env: SEED BASE GATE REGEN PR_LINT CLOSING_LINT [MAX_GATES] [ASK_SECONDS] [ASK_FLOOR]
#                                                        [MASTER_VERIFIED_TREE]
#                                                        [MASTER_VERIFIED_C]
#   merge_train.sh land  <in-dir>                   env: REMOTE RUN_URL [CLOSING_LINT] [GITHUB_STEP_SUMMARY]
# Environment for all: GITHUB_REPOSITORY (owner/name), GH_TOKEN for plan/land.
set -euo pipefail

LABEL=merge-ready
REPO="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY must name owner/repo}"
CHECK_NAME="bootstrap + blz check"   # the required check of the master ruleset

# {body, closes} of pull request <n>: its description, and the issues of this
# repository GitHub says it closes when it merges — its own reading of the
# description, and the issues linked by hand. `plan` and `land` both ask here, so
# the two can differ only when the pull request did. A query of the API, not
# `gh pr --json`: the runner image's gh does not know that field (W9 of
# tools/lint_gate_workflows.sh). Every page is read, and a list shorter than its
# own total is a failure, never an answer. Two retries, then exit 1.
PR_SAYS_QUERY='query($owner: String!, $name: String!, $number: Int!, $endCursor: String) {
    repository(owner: $owner, name: $name) { pullRequest(number: $number) {
        body
        closingIssuesReferences(first: 100, after: $endCursor) {
            totalCount pageInfo { hasNextPage endCursor } nodes { number repository { nameWithOwner } } } } } }'
pr_says() {
    local n=$1 wait pages
    for wait in ${TRAIN_RETRY_WAITS:-3 10} last; do
        if pages=$(gh api graphql --paginate -f query="$PR_SAYS_QUERY" -f owner="${REPO%%/*}" -f name="${REPO#*/}" -F number="$n") \
            && jq -ces --arg repo "$REPO" '
                map(.data.repository.pullRequest) | if length == 0 or any(. == null) then error("no such pull request") else . end
                | map(.closingIssuesReferences.nodes[]) as $refs
                | if ($refs | length) != .[0].closingIssuesReferences.totalCount then error("the list is not whole") else . end
                | {body: (.[0].body // ""),
                   closes: [$refs[] | values | select((.repository.nameWithOwner | ascii_downcase) == ($repo | ascii_downcase)) | .number] | unique}
                ' <<< "$pages"; then
            return 0
        fi
        if [ "$wait" = last ]; then break; fi
        echo "::warning::GitHub did not say what #$n closes; asking again in $wait s" >&2
        sleep "$wait"
    done
    return 1
}

# ---------------------------------------------------------------- plan

# The queue: open, non-draft pull requests into master carrying the label,
# ordered by when the label was LAST applied (re-labeling moves a PR to the back).
#
# A run that a label started (EVENT_PR, the pull request it was put on) has that one
# in its queue or says why not. `gh pr list --label` asks GitHub's search index, which
# can trail the label by minutes: an empty answer isn't an empty queue (#1073). The pull
# request itself is read from where it is kept.
cmd_plan() (
    local out=$1 raw lines n at says one why event=${EVENT_PR:-}
    raw=$(mktemp); lines=$(mktemp)
    trap 'rm -f "$raw" "$lines"' EXIT
    gh pr list -R "$REPO" --label "$LABEL" --base master --state open --limit 100 \
        --json number,headRefOid,headRefName,headRepositoryOwner,title,isDraft,labels > "$raw"
    if [ -n "$event" ] && ! jq -e --argjson n "$event" 'any(.[]; .number == $n)' "$raw" > /dev/null; then
        one=$(gh pr view "$event" -R "$REPO" --json number,headRefOid,headRefName,headRepositoryOwner,title,isDraft,labels,state,baseRefName) \
            || { echo "::error::the label on #$event started this run, the listing hasn't it, and GitHub does not show it; no train runs"; exit 1; }
        why=$(jq -r --arg label "$LABEL" 'if .state != "OPEN" then "it is \(.state | ascii_downcase)"
            elif .baseRefName != "master" then "it goes into \(.baseRefName)"
            elif [.labels[].name] | index($label) == null then "it has lost the label since"
            else empty end' <<< "$one")
        if [ -n "$why" ]; then
            echo "::notice::the label on #$event started this run, and it isn't queued: $why"
        else
            echo "::notice::#$event is queued by its own page: the listing trails the label that started this run"
            jq --argjson one "$one" '. + [$one]' "$raw" > "$raw.new" && mv "$raw.new" "$raw"
        fi
    fi
    for n in $(jq -r '.[] | select(.isDraft) | .number' "$raw"); do
        echo "::notice::#$n is a draft; it waits outside the train until it is ready for review"
    done
    for n in $(jq -r '.[] | select(.isDraft | not) | .number' "$raw"); do
        # A pull request an unattended agent opened lands only as the policy
        # admits it (.github/scripts/unattended.sh, docs/ai/skills/10_unattended.md),
        # whoever labelled it. It keeps its label and waits; the owner's daily
        # digest lists it with these reasons.
        if jq -e --argjson n "$n" '.[] | select(.number == $n) | [.labels[].name] | index("unattended")' "$raw" >/dev/null; then
            local why
            if ! why=$("$(dirname "${BASH_SOURCE[0]}")/unattended.sh" admit "$n" 2>&1); then
                echo "::warning::#$n is unattended and not admitted; it waits outside the train:"
                printf '%s\n' "$why"
                continue
            fi
            echo "$why"
        fi
        at=$(gh api --paginate "repos/$REPO/issues/$n/events" \
                --jq ".[] | select(.event == \"labeled\" and .label.name == \"$LABEL\") | .created_at" | tail -n 1)
        says=$(pr_says "$n") || { echo "::error::cannot read the description of #$n and what it closes; no train runs"; exit 1; }
        jq -c --argjson n "$n" --arg at "$at" --slurpfile says <(printf '%s' "$says") '.[] | select(.number == $n) | {
                number,
                head: .headRefOid,
                from: "\(.headRepositoryOwner.login // "unknown")/\(.headRefName)",
                title,
                body: $says[0].body,
                closes: $says[0].closes,
                labeled_at: $at }' "$raw" >> "$lines"
    done
    jq -s 'sort_by(.labeled_at, .number)' "$lines" > "$out"
    echo "queue: $(jq -r 'map("#\(.number)") | join(" ")' "$out")"
)

# ---------------------------------------------------------------- fetch

# Fetch each queued head to refs/train/pr/<n>. The token is passed on the
# command line of this one step and written nowhere, so the `test` phase that
# follows (pull-request code) runs in a clone holding no credential.
cmd_fetch() {
    local queue=$1 n auth
    : "${FETCH_TOKEN:?}"
    auth=$(printf 'x-access-token:%s' "$FETCH_TOKEN" | base64 -w0)
    for n in $(jq -r '.[].number' "$queue"); do
        git -c "http.https://github.com/.extraheader=AUTHORIZATION: basic $auth" \
            fetch -q origin "+refs/pull/$n/head:refs/train/pr/$n" \
            || echo "::warning::cannot fetch #$n"
    done
    # A frozen line's check reads the names it was released with off its tag, and refuses a tree
    # that has none (tools/std_surface.sh). Without the tag every pull request would be blamed for
    # that, so the train stops here: none loses its label.
    if [ -x tools/std_surface.sh ] && grep -q -e '--fetch-tag)' tools/std_surface.sh; then
        GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.https://github.com/.extraheader GIT_CONFIG_VALUE_0="AUTHORIZATION: basic $auth" \
            tools/std_surface.sh --fetch-tag \
            || { echo "::error::No pull request was judged: the line is frozen and its tag isn't there. Run the Release workflow, then this one again."; exit 1; }
    fi
}

# ---------------------------------------------------------------- test

# Callers run inside `if`/`||`, where `set -e` is off — so fail loudly here.
# Forced: a red gate leaves the files it regenerated uncommitted.
checkout_clean() {
    { git checkout -q -f --detach "$1" && git reset -q --hard && git clean -qffdx; } \
        || { echo "::error::cannot check out $1 cleanly"; exit 1; }
}

# Merge pull request <n> onto HEAD; fails with the merge unfinished on a conflict.
# Hooks off: the tree's own hooks are pull-request code, and the commit-msg hook
# asks a merge commit for a Fix-shape trailer.
merge_pr() {
    local msg
    msg=$(jq -r --argjson n "$1" '.[] | select(.number == $n) |
            "Merge pull request #\(.number) from \(.from)\n\n\(.title)"' "$QUEUE")
    git -c core.hooksPath=/dev/null merge -q --no-ff --no-verify -m "$msg" "refs/train/pr/$1" >/dev/null 2>&1
}

# Merge each pull request onto $1 in order. Sets BUILT (the PRs merged) and
# BUILT_TIP. A PR that does not merge cleanly is dropped for good: recorded as a
# conflict with the tip it was merged onto and the PRs ahead of it. So is one
# that merges and leaves a manifest row waiting on an issue that closes when the
# batch lands (closing_ok): no gate is spent, and the one merged last is the one
# that brought the row or the closing line.
merge_onto() {
    local onto=$1 n before; shift
    checkout_clean "$onto"
    BUILT=()
    for n in "$@"; do
        before=$(git rev-parse HEAD)
        if merge_pr "$n"; then
            if closing_ok "$n"; then BUILT+=("$n"); else git reset -q --hard "$before"; fi
        else
            git merge --abort >/dev/null 2>&1 || git reset -q --hard
            jq -nc --argjson n "$n" --arg onto "$onto" --arg ahead "${BUILT[*]}" \
                '{number: $n, onto: $onto, ahead: ($ahead | split(" ") | map(select(length > 0) | tonumber))}' \
                >> "$OUT/conflicts.jsonl"
            echo "#$n does not merge cleanly onto $onto${BUILT[*]:+ + ${BUILT[*]}} — dropped"
        fi
    done
    BUILT_TIP=$(git rev-parse HEAD)
}

# <n> has just been merged: does the tree, with everything that would land with
# it, still hold a manifest row that waits on an issue those pull requests close
# (tools/closing_issues.py, master's copy)? GitHub closes the issue at the
# landing, after every check of it, and master's gate then refuses the row
# (#1256). The set is read from the messages of the commits on top of BASE, and
# from the descriptions and GitHub's own lists, as the queue read them, of the
# pull requests merged so far.
# 0 = it may land; 1 = it is refused, or the check faulted on it (it keeps its
# label), and is recorded either way.
closing_ok() {
    local n=$1 p rc=0 first='' d="$OUT/closing/$1"
    local -a bodies=()
    mkdir -p "$d"
    for p in "${ACCEPTED[@]}" "${BUILT[@]}" "$n"; do
        jq -r --argjson p "$p" '.[] | select(.number == $p) | .body // ""' "$QUEUE" > "$d/body-$p.md"
        bodies+=(--body "#$p's description" "$d/body-$p.md"
                 --closes "#$p, says GitHub" "$(jq -r --argjson p "$p" '.[] | select(.number == $p) | .closes // [] | join(" ")' "$QUEUE")")
    done
    timeout 60 python3 "$CLOSING_LINT" --closing-only --commits "$BASE..HEAD" "${bodies[@]}" \
        > "$d/verdict.txt" 2> "$d/verdict.err" || rc=$?
    if [ "$rc" -eq 0 ]; then return 0; fi
    IFS= read -r first < "$d/verdict.txt" || true
    if [ "$rc" -eq 1 ] && [[ "$first" == "This change closes an issue that a manifest row still waits on"* ]]; then
        echo "#$n is refused: a manifest row waits on an issue that closes when it lands"
        cat "$d/verdict.txt"
        jq -nc --argjson n "$n" --rawfile why "$d/verdict.txt" '{number: $n, kind: "closing", reason: $why}' >> "$OUT/refused.jsonl"
    else
        echo "::error::the closing-issues check faulted on #$n (exit $rc): it keeps its label, is not gated and does not land"
        cat "$d/verdict.txt" "$d/verdict.err"
        jq -nc --argjson n "$n" --arg head "$(git rev-parse "refs/train/pr/$n")" --argjson rc "$rc" --rawfile err "$d/verdict.err" \
            '{number: $n, head: $head, exit: $rc, check: "closing", reason: $err}' >> "$OUT/faulted.jsonl"
        jq --argjson n "$n" 'map(select(.number != $n))' "$QUEUE" > "$QUEUE.tmp" && mv "$QUEUE.tmp" "$QUEUE"
    fi
    return 1
}

# A commit holding <c-file> as build/output.c — the form blitz_gate.sh reads a
# seed in. <commit> is what it was emitted from: its subject names it, as a
# checkpoint's does, and the gate links the C with that commit's lib/.
seed_commit() {
    local blob tree
    blob=$(git hash-object -w "$1")
    tree=$(printf '100644 blob %s\toutput.c\n' "$blob" | git mktree)
    tree=$(printf '040000 tree %s\tbuild\n' "$tree" | git mktree)
    GIT_AUTHOR_NAME=merge-train GIT_AUTHOR_EMAIL=merge-train@localhost \
    GIT_COMMITTER_NAME=merge-train GIT_COMMITTER_EMAIL=merge-train@localhost \
        git commit-tree "$tree" -m "merge train seed: verified output.c (src @ $2)"
}

# The generated files both sides of one of the merges between <onto> and <commit>
# changed (tools/regen.sh --pending), <heads> the heads merged: PENDING is all of
# them, PRE those that need no compiler, and HOOK the command that rewrites the
# others once the tree's compiler is built ("" for none). None on an <onto> of "".
pending_of() {
    local onto=$1 commit=$2 heads=$3 manifest=$4 stage p list
    local -a post=()
    PENDING=(); PRE=(); HOOK=
    : > "$manifest"
    if [ -z "$onto" ]; then return 0; fi
    list=$(bash "$REGEN" --pending "$onto" "$commit") \
        || { echo "::error::tools/regen.sh --pending failed"; exit 1; }
    while IFS=$'\t' read -r stage p; do
        [ -n "$p" ] || continue
        PENDING+=("$p")
        if [ "$stage" = pre ]; then PRE+=("$p"); else post+=("$p"); fi
    done <<< "$list"
    if [ "${#post[@]}" -gt 0 ]; then
        HOOK=$(printf '%q ' bash "$REGEN" --train --stage post --base "$BASE" --onto "$onto" \
                   --heads "$heads" --manifest "$manifest" "${post[@]}")
    fi
}

# Rewrite PRE, of the merges pending_of was given.
regenerate_pre() {
    if [ "${#PRE[@]}" -eq 0 ]; then return 0; fi
    env -u GH_TOKEN -u GITHUB_TOKEN bash "$REGEN" --train --stage pre --base "$BASE" --onto "$1" \
        --heads "$2" --manifest "$3" "${PRE[@]}"
}

# Run the gate on a commit from the current seed ($TIP_SEED), through the
# intermediate <via> when it is not "".
# The gate script is the copy taken from master when the job started ($GATE),
# never the tree's own: a pull request must not be able to rewrite the check
# that judges it.
#
# GATE_ONTO / GATE_HEADS: the tip the batch was merged onto and the heads merged
# ("" for master's own gate). The generated files both sides of one of those
# merges changed are regenerated (tools/regen.sh --pending): the ones that need
# no compiler now, the rest inside the gate once its rebuild has converged
# (BLITZ_REGEN_HOOK, read by `blz check`). A green gate commits them on top of
# <commit>; GATED is the commit whose tree passed, REGENERATED what was rewritten.
gate() {
    local commit=$1 name=$2 via=${3:-} log rc manifest t0=$SECONDS
    local -a pending
    GATES=$((GATES + 1))
    log="$OUT/logs/gate-$GATES-$name.log"
    LAST_LOG=$log
    RED_FILE="$OUT/logs/gate-$GATES-red.txt"; : > "$RED_FILE"
    GATED=$commit; REGENERATED=()
    checkout_clean "$commit"
    : > "$log"
    manifest="$OUT/logs/gate-$GATES-regen.sha256"
    pending_of "${GATE_ONTO:-}" "$commit" "$GATE_HEADS" "$manifest"; pending=("${PENDING[@]}")
    echo "::group::gate $GATES — $name @ $(git rev-parse --short "$commit")${pending[*]:+ (regenerating ${pending[*]})}"
    rc=0
    regenerate_pre "${GATE_ONTO:-}" "$GATE_HEADS" "$manifest" 2>&1 | tee -a "$log" || rc=1
    if [ "$rc" -eq 0 ]; then
        if env -u GH_TOKEN -u GITHUB_TOKEN BLITZ_REGEN_HOOK="$HOOK" BLITZ_RED_FILE="$RED_FILE" bash "$GATE" "$TIP_SEED" "$via" 2>&1 | tee -a "$log"; then rc=0; else rc=1; fi
    fi
    # What lands is what the generators wrote and the checks then read: a
    # regenerated file changed after its regeneration is a red gate.
    if [ "$rc" -eq 0 ] && [ "${#pending[@]}" -gt 0 ]; then
        if [ "$(wc -l < "$manifest")" -ne "${#pending[@]}" ] || ! sha256sum --quiet -c "$manifest" >> "$log" 2>&1; then
            echo "::error::the regenerated files are not what the generators wrote (see $manifest)" | tee -a "$log"
            rc=1
        else
            git add -- "${pending[@]}"
            if ! git diff --cached --quiet; then
                git -c core.hooksPath=/dev/null commit -q --no-verify -m "Regenerate ${pending[*]} on the merged tree

Both sides of a merge in this batch changed them; master's generators
rewrote them on the merged tree (tools/regen.sh, tools/generated.tsv)."
            fi
            GATED=$(git rev-parse HEAD); REGENERATED=("${pending[@]}")
        fi
    fi
    echo "::endgroup::"
    if [ $((SECONDS - t0)) -gt "$GATE_LONGEST" ]; then GATE_LONGEST=$((SECONDS - t0)); fi
    # Said while there is room, and not by the job that runs out of it.
    if [ $((SECONDS - t0)) -gt $((GATE_MINUTES * 30)) ]; then
        echo "::warning::gate $GATES took $(((SECONDS - t0) / 60)) minutes, over half of the $GATE_MINUTES that one is given (GATE_MINUTES, .github/scripts/blitz_gate.sh)"
    fi
    if [ "$rc" -eq 0 ]; then
        echo "gate $GATES ($name): GREEN${REGENERATED[*]:+ — regenerated ${REGENERATED[*]}}"
        cp build/output.c "$OUT/verified/$(git rev-parse "$GATED^{tree}").c"
    else
        echo "gate $GATES ($name): RED — log $log"
    fi
    return "$rc"
}

# Test accepted + the given PRs, through the intermediate $VIA ("" for none).
# 0 = green (accepted advances to that tested commit), 1 = red (FAILED holds the
# PRs merged), 2 = gate budget exhausted.
try_add() {
    if [ "$STOP" -ne 0 ]; then return 2; fi
    if [ "$GATES" -ge "$MAX_GATES" ]; then
        echo "::warning::gate budget ($MAX_GATES runs) exhausted; the remaining pull requests stay queued"
        STOP=1; return 2
    fi
    merge_onto "$ACCEPTED_TIP" "$@"
    if [ "${#BUILT[@]}" -eq 0 ]; then return 0; fi
    local n; GATE_ONTO=$ACCEPTED_TIP; GATE_HEADS=
    for n in "${BUILT[@]}"; do GATE_HEADS+="$(git rev-parse "refs/train/pr/$n") "; done
    if gate "$BUILT_TIP" "$(IFS=-; echo "${BUILT[*]}")" "$VIA"; then
        GATE_ONTO=; GATE_HEADS=
        ACCEPTED_TIP=$GATED
        ACCEPTED+=("${BUILT[@]}")
        if [ "${#REGENERATED[@]}" -gt 0 ]; then
            jq -nc --arg prs "${BUILT[*]}" --arg paths "${REGENERATED[*]}" --arg commit "$GATED" \
                '{prs: ($prs | split(" ") | map(tonumber)), paths: ($paths | split(" ")), commit: $commit}' >> "$OUT/regenerated.jsonl"
        fi
        TIP_SEED=$(seed_commit "$OUT/verified/$(git rev-parse "$GATED^{tree}").c" "$GATED")
        return 0
    fi
    GATE_ONTO=; GATE_HEADS=
    FAILED=("${BUILT[@]}")
    return 1
}

# Is master itself red? Where nothing is accepted yet the tip is master, which no
# gate has passed in this run unless MASTER_STATE says so: it is gated, and a red
# one stops the train.
master_red() {
    if [ "${#ACCEPTED[@]}" -gt 0 ] || [ "$MASTER_STATE" != unknown ]; then return 1; fi
    if gate "$BASE" master; then MASTER_STATE=green; return 1; fi
    MASTER_STATE=red; STOP=1
    echo "::error::master ($BASE) fails the gate on its own — no pull request is blamed"
}

# <n> leaves the train, with <log> for its author: the gate's, or that of the one
# step <asked> it fails.
culprit() {
    local n=$1 log=$2 asked=${3:-}
    cp "$log" "$OUT/logs/pr-$n.log"
    jq -nc --argjson n "$n" --arg onto "$ACCEPTED_TIP" --arg ahead "${ACCEPTED[*]}" --arg log "logs/pr-$n.log" --arg asked "$asked" \
        '{number: $n, onto: $onto, ahead: ($ahead | split(" ") | map(select(length > 0) | tonumber)), log: $log, asked: $asked}' \
        >> "$OUT/culprits.jsonl"
    echo "#$n is red on top of $ACCEPTED_TIP${asked:+ ($asked)} — culprit"
}

# A single pull request, red on top of the accepted tip. Master is tested before
# anyone is blamed, so a red master never strips every label in the queue.
blame() {
    local n=$1 log=$LAST_LOG
    if master_red; then return 0; fi
    culprit "$n" "$log"
}

# The step a red gate stopped at, as `blitz_gate.sh --ask` takes it, read from
# what the gate wrote beside its log (blitz.sh, BLITZ_RED_FILE): the tests of the
# suite that failed, `build` where the rebuild stopped before one did, or a phase.
# Nothing for a gate that stopped anywhere else. The file is the gated tree's
# word, so a name that is no name is nothing too.
red_step() {
    awk '
        $1 == "phase" && NF == 2 && $2 ~ /^[a-z0-9-]+$/ { phase = $2; tests = ""; next }
        $1 == "test" && NF == 2 && $2 ~ /^[A-Za-z0-9_][A-Za-z0-9_.-]*\.(sh|blz)$/ { tests = tests " " $2; next }
        { bad = 1 }
        END {
            if (bad || phase == "") exit
            if (phase != "rebuild") print "phase " phase
            else print (tests == "" ? "build" : "test" tests)
        }' "$1"
}

# Does the accepted tip, with pull request <n> on top of it ("" for the tip
# alone), pass <step>? 0 = it passes, 1 = it fails, 2 = no answer: the merge
# conflicts, the step does not run alone, or ASK_LEFT seconds are over. An answer
# is kept for the tree it is about, and <again> asks past it. ASK_LOG is what the
# step printed. The generated files are rewritten as the gate would.
ask() {
    local n=$1 step=$2 again=${3:-} commit=$ACCEPTED_TIP heads='' rc=0 t0=$SECONDS key manifest
    checkout_clean "$ACCEPTED_TIP"
    if [ -n "$n" ]; then
        if ! merge_pr "$n"; then
            git merge --abort >/dev/null 2>&1 || git reset -q --hard
            echo "  $step — #$n does not merge onto the tip alone: no answer"
            return 2
        fi
        commit=$(git rev-parse HEAD); heads=$(git rev-parse "refs/train/pr/$n")
    fi
    key="$(git rev-parse "$commit^{tree}") $step"
    if [ -z "$again" ] && [ -n "${ANSWERS[$key]:-}" ]; then return "${ANSWERS[$key]}"; fi
    if [ "$ASK_LEFT" -le 0 ]; then return 2; fi
    ASKS=$((ASKS + 1))
    ASK_LOG="$OUT/logs/ask-$ASKS-${n:-tip}.log"
    echo "::group::ask $ASKS — ${n:+#$n on }$(git rev-parse --short "$ACCEPTED_TIP"): $step"
    manifest="$OUT/logs/ask-$ASKS-regen.sha256"
    pending_of "${n:+$ACCEPTED_TIP}" "$commit" "$heads" "$manifest"
    {
        regenerate_pre "$ACCEPTED_TIP" "$heads" "$manifest" || rc=1
        # The compiler is built from the commit, so what it is built from is committed.
        if [ "$rc" -eq 0 ] && [ "${#PRE[@]}" -gt 0 ]; then
            git add -- "${PRE[@]}"
            git diff --cached --quiet || git -c core.hooksPath=/dev/null commit -q --no-verify -m "Regenerate ${PRE[*]}"
        fi
        if [ "$rc" -eq 0 ]; then
            # shellcheck disable=SC2086  # a step is a word list
            env -u GH_TOKEN -u GITHUB_TOKEN BLITZ_REGEN_HOOK="$HOOK" \
                timeout -k 30 "$ASK_LEFT" bash "$GATE" --ask "$TIP_SEED" $step || rc=$?
        fi
    } > "$ASK_LOG" 2>&1
    tail -n 40 "$ASK_LOG"
    echo "::endgroup::"
    ASK_LEFT=$((ASK_LEFT - (SECONDS - t0)))
    case "$rc" in 0|1) ANSWERS[$key]=$rc ;; *) rc=2 ;; esac
    echo "ask $ASKS (${n:+#$n on }the tip: $step): $([ "$rc" -eq 0 ] && echo passes || { [ "$rc" -eq 1 ] && echo FAILS || echo "no answer"; }), $((SECONDS - t0)) s"
    jq -nc --arg n "$n" --arg step "$step" --argjson rc "$rc" --argjson s "$((SECONDS - t0))" \
        '{number: (if $n == "" then null else ($n | tonumber) end), step: $step, answer: ["passes", "fails", "none"][$rc], seconds: $s}' >> "$OUT/asks.jsonl"
    return "$rc"
}

# How long the pull requests of a red batch may be asked one step, in seconds: what
# the longest gate of this run took, since halves cost a whole gate at least. A gate
# that is red stopped before its end, so it says too little and never too much; the
# floor is for one that stopped early. ASK_SECONDS, where it is given, is the answer.
ask_time() {
    if [ -n "$ASK_SECONDS" ]; then echo "$ASK_SECONDS"
    elif [ "$GATE_LONGEST" -gt "$ASK_FLOOR" ]; then echo "$GATE_LONGEST"
    else echo "$ASK_FLOOR"; fi
}

# Of the PRs given, red together, the ones that fail alone, on top of the accepted
# tip, the step their gate stopped at: sets ALONE to them and STEP to the step, or
# leaves ALONE empty where nothing says it — no step runs alone, none fails it alone,
# or asking them all would take longer than a gate does (ask_time), which is what
# halves would cost at least. The tip is asked first: a step that it fails blames nobody, and master is
# then gated whole if nothing says that it is green.
# ALONE is only whom to try without: a wrong one costs a gate.
alone_red() {
    local n rc t0=$SECONDS
    ALONE=(); STEP=$(red_step "$RED_FILE")
    if [ -z "$STEP" ]; then echo "the gate names no step to ask of each pull request: halves"; return 0; fi
    ASK_LEFT=$(ask_time)
    ask "" "$STEP" && rc=0 || rc=$?
    if [ "$rc" -eq 1 ]; then
        echo "the tip itself fails: $STEP"
        master_red || true
    fi
    if [ "$rc" -ne 0 ]; then return 0; fi
    if [ $(((SECONDS - t0) * $#)) -gt "$ASK_LEFT" ]; then
        echo "$STEP takes $((SECONDS - t0)) s, too long to ask of $# pull requests: halves"; return 0
    fi
    for n in "$@"; do
        ask "$n" "$STEP" && rc=0 || rc=$?
        if [ "$rc" -eq 1 ]; then ALONE+=("$n"); fi
    done
    if [ "${#ALONE[@]}" -eq 0 ]; then echo "none of $* fails it alone: halves"; return 0; fi
    echo "red alone: ${ALONE[*]}"
}

# The PRs given are known red together on top of the accepted tip.
bisect() {
    local half rc n
    if [ "$STOP" -ne 0 ]; then return 0; fi
    if [ "$#" -eq 1 ]; then blame "$1"; return 0; fi
    alone_red "$@"
    if [ "$STOP" -ne 0 ]; then return 0; fi
    if [ "${#ALONE[@]}" -gt 0 ]; then
        local step=$STEP
        local -a aside=("${ALONE[@]}") rest=() stand=()
        for n in "$@"; do [[ " ${aside[*]} " == *" $n "* ]] || rest+=("$n"); done
        try_add "${rest[@]}" && rc=0 || rc=$?
        if [ "$rc" -eq 1 ]; then bisect "${FAILED[@]}"; fi
        if [ "$STOP" -ne 0 ]; then return 0; fi
        # The step again, on what the others leave. One that needed another of them
        # passes it now, and is gated like any other: together, where they are several.
        for n in "${aside[@]}"; do
            ASK_LEFT=$(ask_time)
            ask "$n" "$step" again && rc=0 || rc=$?
            if [ "$rc" -eq 1 ]; then culprit "$n" "$ASK_LOG" "$step"; else stand+=("$n"); fi
        done
        if [ "${#stand[@]}" -eq 0 ]; then return 0; fi
        try_add "${stand[@]}" && rc=0 || rc=$?
        if [ "$rc" -eq 1 ]; then bisect "${FAILED[@]}"; fi
        return 0
    fi
    half=$(($# / 2))
    local -a left=("${@:1:half}") right=("${@:half+1}")
    try_add "${left[@]}" && rc=0 || rc=$?
    if [ "$rc" -eq 1 ]; then bisect "${FAILED[@]}"; fi
    if [ "$STOP" -ne 0 ]; then return 0; fi
    try_add "${right[@]}" && rc=0 || rc=$?
    if [ "$rc" -eq 1 ]; then bisect "${FAILED[@]}"; fi
    return 0
}

# Gate the given PRs as one batch on top of the accepted tip (through $VIA),
# bisecting it when it is red.
test_batch() {
    local rc
    if [ "$#" -eq 0 ]; then return 0; fi
    try_add "$@" && rc=0 || rc=$?
    VIA=
    if [ "$rc" -eq 1 ]; then bisect "${FAILED[@]}"; fi
    return 0
}

cmd_test() {
    QUEUE=$1 OUT=$2
    : "${SEED:?}" "${BASE:?}" "${GATE:?}" "${REGEN:?}"
    MAX_GATES=${MAX_GATES:-16}
    ASK_SECONDS=${ASK_SECONDS:-}; ASK_FLOOR=${ASK_FLOOR:-1800}; GATE_LONGEST=0
    mkdir -p "$OUT/logs" "$OUT/verified"
    : > "$OUT/conflicts.jsonl"; : > "$OUT/culprits.jsonl"; : > "$OUT/refused.jsonl"; : > "$OUT/regenerated.jsonl"; : > "$OUT/asks.jsonl"

    # The pinned gate must find its helpers in master's own tree before it gates
    # anyone. If it does not, the fault is the train's: no pull request is
    # gated, none is blamed, and with no result.json `land` removes no label.
    # (A batch whose tree lacks one that master has removed it itself: its gate
    # is red naming the file, and the bisection finds the pull request.)
    checkout_clean "$BASE"
    if ! bash "$GATE" --helpers; then
        echo "::error::the pinned gate cannot run on master ($BASE) — a fault of the train, not of a pull request; nothing is gated and no label is removed"
        exit 3
    fi

    # How a merge resolves is master's to say, not a tree's: the merge driver is
    # the pinned tools/regen.sh (it resolves only what the pinned registry
    # lists), and $GIT_DIR/info/attributes — which outranks every
    # .gitattributes in the tree — resets `merge` for every path and then states
    # master's own attributes. A pull request's .gitattributes cannot change how
    # the pull requests after it in the batch merge.
    git config merge.blz-generated.name "a generated file, left to its generator (tools/regen.sh)"
    git config merge.blz-generated.driver "bash $(printf %q "$REGEN") --merge-driver %O %A %B %P"
    mkdir -p "$(git rev-parse --git-dir)/info"
    { echo '* !merge'; git show "$BASE:.gitattributes" 2>/dev/null || true; } > "$(git rev-parse --git-dir)/info/attributes"

    # The heads were fetched to refs/train/pr/<n> by `fetch`, before any
    # pull-request code ran, with a credential this phase never sees. The head
    # tested is the one fetched; `land` refuses a PR whose head has moved since.
    local n sha via why judged rc first
    local refusal="The pull request's description does not have the project's shape"
    : "${PR_LINT:?}" "${CLOSING_LINT:?}"
    cp "$QUEUE" "$OUT/queue.json"
    QUEUE="$OUT/queue.json"
    : > "$OUT/faulted.jsonl"
    # The description check must work before it judges anyone, in BOTH
    # directions: the pinned checker's own self-test (bodies that must pass,
    # bodies that must be refused for every rule, fault exits, the train's
    # --git-range file list) runs against the pinned hook. A checker that can
    # only refuse would otherwise refuse every pull request as shape; one that
    # can only pass would let every one through. Anything but a clean
    # self-test is a fault of the TRAIN (a missing or broken checker or hook),
    # and the run stops here, before any pull request is judged or gated.
    mkdir -p "$OUT/shape"
    rc=0
    timeout 120 python3 "$PR_LINT" --self-test > "$OUT/shape/canary.txt" 2> "$OUT/shape/canary.err" || rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "::error::the description check does not work (its self-test: exit $rc); the train judges nothing:"
        grep -v '^  ✓' "$OUT/shape/canary.txt" || true
        cat "$OUT/shape/canary.err"
        exit 3
    fi
    # The closing-issues check proves itself the same way.
    mkdir -p "$OUT/closing"
    rc=0
    timeout 120 python3 "$CLOSING_LINT" --self-test > "$OUT/closing/canary.txt" 2> "$OUT/closing/canary.err" || rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "::error::the closing-issues check does not work (its self-test: exit $rc); the train judges nothing:"
        grep -v '^  ✓' "$OUT/closing/canary.txt" || true
        cat "$OUT/closing/canary.err"
        exit 3
    fi
    for n in $(jq -r '.[].number' "$QUEUE"); do
        if sha=$(git rev-parse -q --verify "refs/train/pr/$n^{commit}"); then
            # The description has the project's shape (tools/lint_pr_body.py,
            # master's copy, pinned like the gate): judged on the body as the
            # queue read it, the paths the head changes since master (the
            # checker's own --git-range: a rename at both ends, as pr-shape.yml
            # reads them), and the ROADMAP of the head, where a
            # `patch DEBT(<slug>)` must be answered. A pull request that fails
            # it spends no gate. What was judged stays in the result artifact,
            # under shape/<n>/; the verdict is the checker's stdout alone.
            #
            # Exit 0 passes; exit 1 with the refusal line first refuses. Any
            # other outcome — a fault (exit 3), a crash, the 60 s bound — is a
            # fault on THIS pull request: it keeps its label, is not gated and
            # does not land, its author is told once per head (by `land`), and
            # the train goes on with the others.
            judged="$OUT/shape/$n"; mkdir -p "$judged"
            jq -r --argjson n "$n" '.[] | select(.number == $n) | .body' "$QUEUE" > "$judged/body.md"
            git show "$sha:docs/ai/ROADMAP.md" > "$judged/ROADMAP.md" 2>/dev/null || : > "$judged/ROADMAP.md"
            rc=0
            timeout 60 python3 "$PR_LINT" --body "$judged/body.md" --git-range "$BASE...$sha" \
                --roadmap "$judged/ROADMAP.md" > "$judged/verdict.txt" 2> "$judged/verdict.err" || rc=$?
            first=
            IFS= read -r first < "$judged/verdict.txt" || true
            if [ "$rc" -ne 0 ] && { [ "$rc" -ne 1 ] || [[ "$first" != "$refusal"* ]]; }; then
                echo "::error::the description check faulted on #$n (exit $rc): it keeps its label, is not gated and does not land"
                cat "$judged/verdict.txt" "$judged/verdict.err"
                jq -nc --argjson n "$n" --arg head "$sha" --argjson rc "$rc" --rawfile err "$judged/verdict.err" \
                    '{number: $n, head: $head, exit: $rc, reason: $err}' >> "$OUT/faulted.jsonl"
                jq --argjson n "$n" 'map(select(.number != $n))' "$QUEUE" > "$QUEUE.tmp"
            elif [ "$rc" -eq 1 ]; then
                echo "#$n is refused: its description does not have the project's shape"
                jq -nc --argjson n "$n" --rawfile why "$judged/verdict.txt" \
                    '{number: $n, kind: "shape", reason: $why}' >> "$OUT/refused.jsonl"
                jq --argjson n "$n" --arg sha "$sha" \
                    'map(if .number == $n then .head = $sha | .via = "" else . end)' "$QUEUE" > "$QUEUE.tmp"
            # The intermediate the head names, read by the pinned gate script.
            elif via=$(bash "$GATE" --via-of "$sha" 2> "$OUT/via-$n.err"); then
                jq --argjson n "$n" --arg sha "$sha" --arg via "$via" \
                    'map(if .number == $n then .head = $sha | .via = $via else . end)' "$QUEUE" > "$QUEUE.tmp"
            else
                why=$(sed 's/^::error:://' "$OUT/via-$n.err")
                echo "#$n is refused: $why"
                jq -nc --argjson n "$n" --arg why "$why" '{number: $n, kind: "via", reason: $why}' >> "$OUT/refused.jsonl"
                jq --argjson n "$n" --arg sha "$sha" \
                    'map(if .number == $n then .head = $sha | .via = "" else . end)' "$QUEUE" > "$QUEUE.tmp"
            fi
        else
            echo "::warning::#$n was not fetched — it stays queued, untested"
            jq --argjson n "$n" 'map(select(.number != $n))' "$QUEUE" > "$QUEUE.tmp"
        fi
        mv "$QUEUE.tmp" "$QUEUE"
    done

    GATE_MINUTES=$(bash "$GATE" --minutes)
    GATES=0; ASKS=0; ASK_LEFT=0; ASK_LOG=; declare -gA ANSWERS=()
    STOP=0; MASTER_STATE=unknown; LAST_LOG=; RED_FILE=; HOOK=; GATE_ONTO=; GATE_HEADS=; GATED=; REGENERATED=()
    # MASTER_VERIFIED_TREE: a tree an earlier run's gate passed (its
    # verified-tree artifact). When it is BASE's tree, master is already known
    # green and `blame` does not spend a gate run re-deriving it. Any other
    # value — master moved since it was looked up — is ignored.
    if [ -n "${MASTER_VERIFIED_TREE:-}" ] && [ "$MASTER_VERIFIED_TREE" = "$(git rev-parse "$BASE^{tree}")" ]; then
        MASTER_STATE=green
        echo "master ($BASE) has a verified tree — a red pull request is blamed without gating master again"
    fi
    ACCEPTED_TIP=$BASE; ACCEPTED=(); FAILED=(); BUILT=(); VIA=
    # MASTER_VERIFIED_C: the output.c of MASTER_VERIFIED_TREE. It seeds the
    # first batch when that tree is BASE's; otherwise the checkpoint does.
    TIP_SEED=$SEED
    if [ "$MASTER_STATE" = green ] && [ -s "${MASTER_VERIFIED_C:-}" ]; then
        TIP_SEED=$(seed_commit "$MASTER_VERIFIED_C" "$BASE")
        echo "seeded from master's verified output.c ($TIP_SEED), not the checkpoint"
    fi
    # In label order: the pull requests between two that name an intermediate
    # are one batch; each that names one is a batch of its own, gated through it.
    local -a batch=()
    local -A refused=()
    for n in $(jq -r '.number' "$OUT/refused.jsonl"); do refused[$n]=1; done
    for n in $(jq -r '.[].number' "$QUEUE"); do
        if [ -n "${refused[$n]:-}" ]; then continue; fi
        via=$(jq -r --argjson n "$n" '.[] | select(.number == $n) | .via' "$QUEUE")
        if [ -z "$via" ]; then batch+=("$n"); continue; fi
        test_batch "${batch[@]}"; batch=()
        VIA=$via; test_batch "$n"
    done
    test_batch "${batch[@]}"

    if [ "$ACCEPTED_TIP" != "$BASE" ]; then
        git update-ref refs/train/final "$ACCEPTED_TIP"
        git bundle create "$OUT/train.bundle" refs/train/final "^$BASE"
        mkdir -p "$OUT/final"
        cp "$OUT/verified/$(git rev-parse "$ACCEPTED_TIP^{tree}").c" "$OUT/final/output.c"
    fi

    jq -n --arg base "$BASE" --arg final "$ACCEPTED_TIP" --arg seed "$SEED" \
          --argjson gates "$GATES" --arg master "$MASTER_STATE" \
          --arg accepted "${ACCEPTED[*]}" \
          --slurpfile queue "$QUEUE" \
          --slurpfile conflicts "$OUT/conflicts.jsonl" \
          --slurpfile culprits "$OUT/culprits.jsonl" \
          --slurpfile refused "$OUT/refused.jsonl" \
          --slurpfile faulted "$OUT/faulted.jsonl" \
          --slurpfile regenerated "$OUT/regenerated.jsonl" \
          --slurpfile asks "$OUT/asks.jsonl" '
        ($queue[0]) as $q
        | ($accepted | split(" ") | map(select(length > 0) | tonumber)) as $acc
        | def head($n): ($q[] | select(.number == $n) | .head);
          {
            base: $base, final: $final, seed: $seed, gates: $gates,
            master_red: ($master == "red"),
            landed:    [$acc[] as $n | {number: $n, head: head($n)}],
            conflicts: [$conflicts[] | . + {head: head(.number)}],
            culprits:  [$culprits[]  | . + {head: head(.number)}],
            refused:   [$refused[]   | . + {head: head(.number)}],
            faulted:   $faulted,
            regenerated: $regenerated,
            asks: $asks,
            untested:  [$q[].number | select(. as $n
                          | ($acc | index($n)) == null
                          and ([$conflicts[].number] | index($n)) == null
                          and ([$culprits[].number]  | index($n)) == null
                          and ([$refused[].number]   | index($n)) == null)]
          }' > "$OUT/result.json"
    cat "$OUT/result.json"

    if [ "$MASTER_STATE" = red ]; then exit 1; fi
}

# ---------------------------------------------------------------- land

# Everything GitHub refuses here is a warning, and the next pull request, the landing and
# the re-run go on; UNSAID holds what an author was not told, and ends the run red.
UNSAID=()

comment() { # <pr> <body-file>
    local wait
    for wait in ${TRAIN_RETRY_WAITS:-3 10} last; do
        if gh pr comment "$1" -R "$REPO" --body-file "$2" > /dev/null; then return 0; fi
        if [ "$wait" != last ]; then sleep "$wait"; fi
    done
    echo "::warning::GitHub refuses a comment on #$1; it reads: $(head -n 1 "$2")"
    return 1
}

unlabel() {
    local said
    if said=$(gh api -X DELETE "repos/$REPO/issues/$1/labels/$LABEL" 2>&1 >/dev/null); then return 0; fi
    if [[ "$said" == *"HTTP 404"* ]]; then return 0; fi      # it hasn't the label any more
    echo "::warning::GitHub does not take the label \`$LABEL\` off #$1: $said"
    UNSAID+=("#$1 keeps a label it has lost")
}

# A pull request leaves the train here, whatever for: it is told why, and then its label
# goes. The reason is in the run's summary too. Where the comment is refused, the label
# stays, so that the next train judges it again and says it then, once: a check run on
# its head remembers the head and master it was judged on, and holds the reason. The second
# time, or where that can't be written or read, the label goes with the reason in the
# summary alone.
KEPT="merge train: a reason its comment could not say"
drop() { # <pr> <head> <base> <body-file>
    local n=$1 head=$2 base=$3 body=$4 on
    { echo "#### #$n, at \`$head\`"; echo; cat "$body"; echo; } >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
    if comment "$n" "$body"; then unlabel "$n"; return 0; fi
    if on=$(gh api --paginate "repos/$REPO/commits/$head/check-runs?check_name=$(jq -rn --arg k "$KEPT" '$k | @uri')" --jq '.check_runs[].output.title') \
        && ! grep -qxF "judged on master $base" <<< "$on" \
        && gh api -X POST "repos/$REPO/check-runs" -f name="$KEPT" -f head_sha="$head" -f status=completed -f conclusion=neutral \
            -f "output[title]=judged on master $base" -f "output[summary]=$(head -c 60000 "$body")" > /dev/null; then
        UNSAID+=("#$n is to leave the train, was not told, and keeps its label for one train more")
    else
        unlabel "$n"
        UNSAID+=("#$n left the train and was not told why; the reason is in this run's summary")
    fi
}

# "open|<head>|<labeled>" for a pull request, as GitHub sees it now.
pr_state() {
    gh pr view "$1" -R "$REPO" --json state,headRefOid,labels \
        --jq "[.state, .headRefOid, ([.labels[].name] | index(\"$LABEL\") != null)] | map(tostring) | join(\"|\")"
}

# Whether a pull request that is to leave, or to be told something, is still the one that
# was tested. Where GitHub doesn't say, nothing is done to it, and the run says so and is red.
still() { # <pr> <head>
    local now
    now=$(pr_state "$1") || { UNSAID+=("GitHub does not show #$1, which was to be told something: it was not, and keeps its label"); return 1; }
    [ "$now" = "OPEN|$2|true" ]
}

rerun() {
    echo "::notice::$1 — re-running the train"
    gh workflow run merge-train.yml -R "$REPO" --ref master
}

# The issues a pull request closes by what is not in its commits: the JSON on
# stdin is {body, closes}, a queue entry or the same read again.
closes_outside_commits() (
    entry=$(cat); d=$(mktemp -d)
    trap 'rm -rf "$d"' EXIT
    jq -r '.body // ""' <<< "$entry" > "$d/body.md" || exit 1
    closes=$(jq -r '.closes // [] | join(" ")' <<< "$entry") || exit 1
    python3 "${CLOSING_LINT:-$PWD/tools/closing_issues.py}" --list --body body "$d/body.md" --closes github "$closes"
)

cmd_land() {
    local in=$1 r final base n head want ahead asked tested body total mark judge tool dir judged now
    local -a dropped=()
    r="$in/result.json"
    final=$(jq -r .final "$r"); base=$(jq -r .base "$r")
    : "${REMOTE:?}" "${RUN_URL:?}"

    # 1. Land only what is still asked for, at the head that was tested.
    for n in $(jq -r '.landed[].number' "$r"); do
        want="OPEN|$(jq -r --argjson n "$n" '.landed[] | select(.number == $n) | .head' "$r")|true"
        now=$(pr_state "$n") || { rerun "GitHub does not show #$n, so it is not known whether it changed while the train tested it"; return 0; }
        if [ "$now" != "$want" ]; then
            rerun "#$n changed (new commits, closed, or unlabeled) while the train tested it"
            return 0
        fi
        # A description edited since the queue was read may close an issue no
        # check here has seen (#1256). The tested commit holds every pull request
        # of the batch, so it does not land. The one that changed leaves the
        # train with a comment, as it would hold the others up again each time it
        # changed; they keep their labels, and the next train takes them. A set
        # that cannot be read fails the run before master moves, and starts no
        # other.
        judged=$(jq -c --argjson n "$n" '.[] | select(.number == $n)' "$in/queue.json" | closes_outside_commits) \
            && now=$(pr_says "$n" | closes_outside_commits) \
            || { echo "::error::cannot read which issues #$n closes; nothing lands"; exit 1; }
        if [ "$now" != "$judged" ]; then
            {
                echo "Removed from the merge train: **this pull request closes other issues than when the train judged it** (then: ${judged:-none}; now: ${now:-none})."
                echo
                echo "Its description, or the issues linked to it, changed while the train ran, so nothing landed. No check has judged the new set against the manifests' rows (tools/closing_issues.py). Once the description is final, add the \`$LABEL\` label again. Run: $RUN_URL"
            } > "$in/body"
            drop "$n" "$(jq -r --argjson n "$n" '.landed[] | select(.number == $n) | .head' "$r")" "$base" "$in/body"; dropped+=("#$n")
        fi
    done
    if [ "${#dropped[@]}" -gt 0 ]; then
        rerun "${dropped[*]} closed other issues than when judged, and left the train"
        return 0
    fi

    # 2. Fast-forward master to the tested commit.
    if [ "$final" != "$base" ]; then
        git fetch -q "$in/train.bundle" "refs/train/final:refs/train/final"
        [ "$(git rev-parse refs/train/final)" = "$final" ] || { echo "::error::bundle does not hold $final"; exit 1; }
        git merge-base --is-ancestor "$base" "$final" || { echo "::error::$final does not descend from $base"; exit 1; }

        # The ruleset requires "$CHECK_NAME" from GitHub Actions on the commit
        # master moves to. The train IS that check for this commit: publish the
        # commit on a scratch branch, record the verdict on it, then move master.
        git push -q --force "$REMOTE" "$final:refs/heads/merge-train/candidate"
        gh api -X POST "repos/$REPO/check-runs" \
            -f name="$CHECK_NAME" -f head_sha="$final" -f status=completed -f conclusion=success \
            -f "output[title]=Merge train: blz check passed on this exact commit" \
            -f "output[summary]=Tested by the merge train in $RUN_URL" >/dev/null
        if ! git push "$REMOTE" "$final:refs/heads/master"; then
            git push -q "$REMOTE" --delete refs/heads/merge-train/candidate || true
            rerun "master moved while the train tested; the fast-forward was rejected"
            return 0
        fi
        git push -q "$REMOTE" --delete refs/heads/merge-train/candidate || true
        echo "master -> $final"
        tested=$(jq -r '[.landed[] | "#\(.number)"] | join(", ")' "$r")
        for n in $(jq -r '.landed[].number' "$r"); do
            printf 'Landed on master in %s by the merge train (%s), tested together with: %s.\n' \
                "$final" "$RUN_URL" "$tested" > "$in/body"
            # The generated files its batch changed on both sides: rewritten by
            # master's generators in a commit of their own, before the gate read them.
            jq -r --argjson n "$n" '.regenerated[]? | select(.prs | index($n)) |
                "\nRegenerated on the merged tree (both sides changed them; master'"'"'s generators, `tools/regen.sh`): \(.paths | map("`\(.)`") | join(", ")) in \(.commit)."' \
                "$r" >> "$in/body"
            comment "$n" "$in/body" || true
        done
    fi

    # 3. Conflicts and culprits leave the train — unless the author has
    #    already pushed past the head that was tested; then the next run retests.
    for n in $(jq -r '.conflicts[].number' "$r"); do
        head=$(jq -r --argjson n "$n" '.conflicts[] | select(.number == $n) | .head' "$r")
        still "$n" "$head" || continue
        ahead=$(jq -r --argjson n "$n" '.conflicts[] | select(.number == $n) | .ahead | map("#\(.)") | join(", ")' "$r")
        {
            echo "Removed from the merge train: **conflict with master**."
            echo
            echo "\`$head\` does not merge cleanly onto master \`$base\`${ahead:+ plus the pull requests ahead of it in the train ($ahead)}."
            echo "Merge or rebase onto master, then add the \`$LABEL\` label again. Run: $RUN_URL"
        } > "$in/body"
        drop "$n" "$head" "$base" "$in/body"
    done
    for n in $(jq -r '.culprits[].number' "$r"); do
        head=$(jq -r --argjson n "$n" '.culprits[] | select(.number == $n) | .head' "$r")
        still "$n" "$head" || continue
        ahead=$(jq -r --argjson n "$n" '.culprits[] | select(.number == $n) | .ahead | map("#\(.)") | join(", ")' "$r")
        asked=$(jq -r --argjson n "$n" '.culprits[] | select(.number == $n) | .asked // ""' "$r")
        {
            echo "Removed from the merge train: **\`blz check\` fails** on master${ahead:+ + $ahead} + this pull request (\`$head\`), while master${ahead:+ + $ahead} alone passes."
            echo
            if [ -n "$asked" ]; then
                echo "The gate of a batch that held it stopped at one step (\`$asked\`). Run alone, that step fails on the tree above and passes without this pull request; nothing else of the check was run on it."
                echo
            fi
            echo "Last 80 lines of the $([ -n "$asked" ] && echo "step's" || echo gate) log (full log: the \`merge-train-result\` artifact of $RUN_URL):"
            echo
            echo '````'
            sed 's/\x1b\[[0-9;]*[A-Za-z]//g' "$in/$(jq -r --argjson n "$n" '.culprits[] | select(.number == $n) | .log' "$r")" | tail -n 80 | cut -c1-600      # a comment holds 65,536 characters
            echo '````'
            echo
            echo "Fix it, then add the \`$LABEL\` label again."
        } > "$in/body"
        drop "$n" "$head" "$base" "$in/body"
    done
    for n in $(jq -r '.refused[].number' "$r"); do
        head=$(jq -r --argjson n "$n" '.refused[] | select(.number == $n) | .head' "$r")
        still "$n" "$head" || continue
        if [ "$(jq -r --argjson n "$n" '.refused[] | select(.number == $n) | .kind' "$r")" = shape ]; then
            {
                echo "Removed from the merge train: **the description does not have the project's shape**, so no gate ran."
                echo
                echo '````'
                # A comment holds at most 65,536 characters: the first 200 lines,
                # and the count of the rest, which the artifact holds in full.
                jq -r --argjson n "$n" '.refused[] | select(.number == $n) | .reason' "$r" > "$in/reason"
                head -n 200 "$in/reason" | cut -c1-250
                total=$(wc -l < "$in/reason")
                if [ "$total" -gt 200 ]; then
                    echo "… and $((total - 200)) more lines: shape/$n/verdict.txt in the merge-train-result artifact of $RUN_URL"
                fi
                echo '````'
                echo
                echo "The shape is \`.github/pull_request_template.md\`; the rules are docs/ai/skills/09_github.md \"The description\". Edit the description (the \`PR shape\` check re-runs on the edit), then add the \`$LABEL\` label again. Run: $RUN_URL"
            } > "$in/body"
        elif [ "$(jq -r --argjson n "$n" '.refused[] | select(.number == $n) | .kind' "$r")" = closing ]; then
            jq -r --argjson n "$n" '.refused[] | select(.number == $n) | .reason' "$r" > "$in/reason"
            {
                echo "Removed from the merge train: **a manifest row waits on an issue that would close when this lands**, so no gate ran. Master's own gate refuses such a row from the moment the issue closes."
                echo
                echo '````'
                head -n 60 "$in/reason" | cut -c1-250
                total=$(wc -l < "$in/reason")
                if [ "$total" -gt 60 ]; then
                    echo "… and $((total - 60)) more lines: closing/$n/verdict.txt in the merge-train-result artifact of $RUN_URL"
                fi
                echo '````'
                echo
                echo "The rows are those of the merged tree, so one may have come from master or from a pull request ahead of this one. Merge master, change the rows or the closing line, then add the \`$LABEL\` label again. Run: $RUN_URL"
            } > "$in/body"
        else
            {
                echo "Removed from the merge train: **its \`Bootstrap-via:\` intermediate is refused**, so no gate ran."
                echo
                jq -r --argjson n "$n" '.refused[] | select(.number == $n) | .reason' "$r"
                echo
                echo "The head (\`$head\`) names at most one intermediate, an ancestor of itself that the seed can build. Fix the trailer or drop it, then add the \`$LABEL\` label again. Run: $RUN_URL"
            } > "$in/body"
        fi
        drop "$n" "$head" "$base" "$in/body"
    done

    # A check of the train's own (the description's shape, or the closing issues)
    # faulted on these: each keeps its label and waits,
    # unjudged and ungated. Its author is told once per head — a later run on the
    # same head finds the comment and says nothing more.
    for n in $(jq -r '(.faulted // [])[].number' "$r"); do
        head=$(jq -r --argjson n "$n" '.faulted[] | select(.number == $n) | .head' "$r")
        still "$n" "$head" || continue
        gh api --paginate "repos/$REPO/issues/$n/comments" --jq '.[].body' > "$in/comments" \
            || { UNSAID+=("the check faulted on #$n, and GitHub does not show whether it was told"); continue; }
        if [ "$(jq -r --argjson n "$n" '.faulted[] | select(.number == $n) | .check // "shape"' "$r")" = closing ]; then
            mark="closing-fault" judge="which issues this closes" tool=tools/closing_issues.py dir=closing
        else
            mark="pr-shape-fault" judge="this description" tool=tools/lint_pr_body.py dir=shape
        fi
        if grep -qF "<!-- $mark $head -->" "$in/comments"; then
            continue
        fi
        jq -r --argjson n "$n" '.faulted[] | select(.number == $n) | .reason' "$r" > "$in/reason"
        {
            echo "<!-- $mark $head -->"
            echo "The merge train **could not judge $judge**: $tool faulted (exit $(jq -r --argjson n "$n" '.faulted[] | select(.number == $n) | .exit' "$r")) on \`$head\`."
            echo
            echo "This pull request keeps the \`$LABEL\` label but is not gated and does not land while the check faults on it; the other pull requests go on. Nothing here is a verdict on the text. The checker's error (full output: \`$dir/$n/\` in the \`merge-train-result\` artifact of $RUN_URL):"
            echo
            echo '````'
            head -c 4000 "$in/reason"
            echo
            echo '````'
            echo
            echo "A fault is the checker's defect ($tool): report it with this description as the reproduction."
        } > "$in/body"
        comment "$n" "$in/body" || UNSAID+=("the check faulted on #$n, which was not told")
    done

    # 4. Pull requests the gate budget did not reach: go again, if this run
    #    made progress (otherwise a retry would repeat the same runs).
    if [ "$(jq '.untested | length' "$r")" -gt 0 ] \
       && [ "$(jq '(.landed | length) + (.culprits | length) + (.conflicts | length) + (.refused | length)' "$r")" -gt 0 ]; then
        rerun "$(jq -r '.untested | map("#\(.)") | join(", ")' "$r") not reached by this run"
    fi
}

# ---------------------------------------------------------------- main

case "${1:-}" in
    plan) shift; cmd_plan "$@" ;;
    fetch) shift; cmd_fetch "$@" ;;
    test) shift; cmd_test "$@" ;;
    land)
        shift; cmd_land "$@"
        if [ "${#UNSAID[@]}" -gt 0 ]; then printf '::error::%s\n' "${UNSAID[@]}"; exit 1; fi ;;
    *) echo "usage: merge_train.sh plan|fetch|test|land ..." >&2; exit 2 ;;
esac
