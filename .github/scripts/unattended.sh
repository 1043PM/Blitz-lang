#!/usr/bin/env bash
#
# Unattended work: what an agent working with no one watching may pick, what it
# may land, and what it reports. docs/ai/skills/10_unattended.md is the policy;
# this script is the part of it a machine holds.
#
# The policy in one line: an unattended agent fixes a BUG or a DEBT that
# already has an issue, in a small pull request that a SECOND agent reviewed,
# and touches nothing that sets the rules; everything else waits for the owner,
# and the owner hears about it once a day.
#
#   pick              the issues an unattended agent may take, best first (JSON lines)
#   admit <pr>        exit 0 when <pr> may enter the merge train unattended;
#                     otherwise prints each reason and exits 1
#   label <pr>        admit, then label it merge-ready — the ONE way an
#                     unattended pull request is labelled
#   claimed <issue>   exit 0 when no open pull request names <issue>; otherwise
#                     prints the ones that do and exits 1 — asked by EVERY
#                     session before it starts on an issue, attended or not
#   digest [hours]    the owner's daily report, as markdown (default 24 h); it
#                     lists the merges that skipped admission and would have
#                     failed its size or rule-path check unreviewed
#   budget <5h%> <week%> <week-resets-at> [--priority]
#                     exit 0 when the usage quota leaves room to START an item
#   slots             how many jobs of each weight this machine runs at once
#   run heavy|light -- <cmd...>
#                     run a job in its slot, under its memory bound
#   critic <title> <brief> <out> [model]
#                     a second opinion from another lab through opencode, under
#                     the OpenRouter spend cap
#   --self-test       the admission and budget rules against fixtures
#
# The merge train (merge_train.sh plan) runs `admit` on every queued pull
# request labelled `unattended`, so a pull request that skips `label` waits
# outside the train with its reasons, whoever put the label on it.
#
# Environment: GITHUB_REPOSITORY (owner/name; default: the origin remote),
# GH_TOKEN or a logged-in gh.
set -euo pipefail

# Every scratch directory a command makes is added to UNATTENDED_SCRATCH as
# "<pid> <path>", and the EXIT trap of the process that made it removes it,
# whatever the command's outcome. A function's own `trap … RETURN` does not run
# when `exit` or `set -e` ends the script inside it; and a subshell inherits
# neither the parent's EXIT trap nor a way to add to its array, so a process
# re-arms the trap when it adds a path, and removes only its own
# (tools/lint_scratch_cleanup.py).
UNATTENDED_SCRATCH=()
unattended_cleanup() {
    local e
    for e in ${UNATTENDED_SCRATCH[@]+"${UNATTENDED_SCRATCH[@]}"}; do
        [ "${e%% *}" = "$BASHPID" ] && rm -rf -- "${e#* }"
    done
    return 0
}
trap unattended_cleanup EXIT

# ---------------------------------------------------------------- the policy

LABEL_UNATTENDED=unattended     # opened by an unattended agent
LABEL_OWNER=needs-owner         # waits for a decision only the owner makes
MAX_WRITTEN_LINES=1500          # additions + deletions, generated files excluded
# Issue kinds an unattended agent may take: a defect or a recorded debt.
TAKE_LABELS='bug debt'
# Issue kinds that are decisions, not fixes.
# swap:retires marks a defect of the lifetime checker the model replaces: the
# owner decided no fix goes into it (#902), so it is not work to take.
SKIP_LABELS='needs-owner research enhancement launch swap:retires'
# Paths whose change changes the rules or the language itself — the judge
# (.github/, the hooks), the agents' instructions (CLAUDE.md, .claude/, this policy), the
# syntax (lexer, parser) and the promised std surface. A change there is the
# owner's, however small.
OWNER_PATHS='^(\.github/|tools/hooks/|CLAUDE\.md$|\.claude/|docs/ai/skills/10_unattended\.md$|src/lexer\.blz$|src/parser[^/]*\.blz$|std/surface\.txt$|\.gitattributes$)'
# The reviewer's verdict, one comment per head it reviewed:
#   <!-- unattended-review: approve <head-sha> -->   or   ... request-changes <head-sha> -->
REVIEW_RE='<!-- unattended-review: (approve|request-changes) ([0-9a-f]{40}) -->'
# Takes precedence in `pick`, and may spend ahead of the weekly pace (budget).
LABEL_PRIORITY=priority

# The usage quota: a 5-hour window and a weekly one. The week is spent at an
# even pace over its 7 days, OWNER_RESERVE percent of it is never spent
# unattended — it is kept for attended sessions — and a `priority` item may
# spend up to one day ahead of the pace.
OWNER_RESERVE=15
FIVE_H_START_MAX=60   # a new item starts only below this share of the 5-hour window
# OpenRouter spend for unattended critics, in USD (opencode records each
# session's cost; a critic's session title starts with CRITIC_PREFIX).
# A workflow red on master this long is a `priority` defect.
RED_PRIORITY_HOURS=24
CRITIC_DAY_USD=1.50
CRITIC_WEEK_USD=5.00
CRITIC_PREFIX=u-critic-
CRITIC_MODEL=openrouter/moonshotai/kimi-k3.1-pro
CRITIC_OUTPUT_TOKENS=12000

repo() {
    if [ -n "${GITHUB_REPOSITORY:-}" ]; then echo "$GITHUB_REPOSITORY"; return; fi
    git remote get-url origin | sed -E 's#^(https://github\.com/|git@github\.com:)##; s#\.git$##'
}

# ---------------------------------------------------------------- admit

# The lines a pull request WROTE: additions + deletions over the files git does
# not mark `linguist-generated` (.gitattributes) — a regenerated certificate or
# profile is the generator's output, not code someone has to read. A generated
# file that is not marked counts, which refuses the pull request toward the
# owner: the error runs toward more review, never less.
written_lines() { # <files.json: [{path, additions, deletions}]>
    local total=0 path n gen
    while IFS=$'\t' read -r path n; do
        gen=$(git check-attr linguist-generated -- "$path" | awk -F': ' '{print $3}')
        [ "$gen" = true ] && continue
        total=$((total + n))
    done < <(jq -r '.[] | [.path, (.additions + .deletions)] | @tsv' "$1")
    echo "$total"
}

# admit_from <pr.json> <comments.txt> <issues.json> — the rules, on data alone,
# so the self-test runs them without the network. pr.json: {number, headRefOid,
# body, labels:[{name}], files:[{path,additions,deletions}]}; issues.json: the
# issues `Fixes #N` names, [{number, state, labels:[{name}]}].
admit_from() {
    local pr=$1 comments=$2 issues=$3 bad=0 head n lines l verdict
    say() { echo "  refused: $1"; bad=1; }
    head=$(jq -r .headRefOid "$pr")

    jq -e --arg l "$LABEL_UNATTENDED" '[.labels[].name] | index($l)' "$pr" >/dev/null \
        || say "not labelled \`$LABEL_UNATTENDED\` — admission is for unattended pull requests"
    jq -e --arg l "$LABEL_OWNER" '[.labels[].name] | index($l)' "$pr" >/dev/null \
        && say "labelled \`$LABEL_OWNER\`: it waits for the owner"

    # A1 — it closes an issue an unattended agent may take.
    if [ "$(jq length "$issues")" -eq 0 ]; then
        say "its description names no \`Fixes #N\`: an unattended change closes a bug or debt issue"
    fi
    for n in $(jq -r '.[].number' "$issues"); do
        [ "$(jq -r --argjson n "$n" '.[] | select(.number == $n) | .state' "$issues")" = OPEN ] \
            || say "#$n is not open"
        local kinds; kinds=$(jq -r --argjson n "$n" '.[] | select(.number == $n) | [.labels[].name] | join(" ")' "$issues")
        local ok=0
        for l in $TAKE_LABELS; do [[ " $kinds " == *" $l "* ]] && ok=1; done
        [ "$ok" = 1 ] || say "#$n is not labelled $(sed 's/ / or /' <<<"$TAKE_LABELS")"
        for l in $SKIP_LABELS; do [[ " $kinds " == *" $l "* ]] && say "#$n is labelled \`$l\`: a decision, not a fix"; done
    done

    # A2 — small enough to have been read.
    lines=$(written_lines <(jq '.files' "$pr"))
    [ "$lines" -le "$MAX_WRITTEN_LINES" ] \
        || say "$lines written lines (generated files excluded) — over $MAX_WRITTEN_LINES"

    # A3 — it changes no rule.
    while IFS= read -r l; do
        say "it changes $l, which only the owner changes"
    done < <(jq -r '.files[].path' "$pr" | grep -E "$OWNER_PATHS" || true)

    # A4 — a second agent reviewed THIS head and approved it. The last verdict
    # for the head counts: a request-changes after an approve withdraws it.
    verdict=$(grep -oE "$REVIEW_RE" "$comments" | awk -v h="$head" '$4 == h {v = $3} END {print v}')
    case "$verdict" in
        approve) ;;
        request-changes) say "the reviewer asked for changes on $head" ;;
        *) say "no reviewer verdict on the head $head (a push after the review needs a new one)" ;;
    esac
    return $bad
}

# unreviewed_from <pr.json> <comments.txt> — for a pull request that did NOT go
# through admission (the owner's own sessions label merge-ready directly), the
# admission checks it would have failed that matter after the fact: too large to
# have been read, or a rule changed, with no second agent's approval of its
# head. Prints one line of reasons, or nothing. A small change with no review is
# not listed: the train's gates are its review.
unreviewed_from() {
    local pr=$1 comments=$2 head lines verdict why=""
    head=$(jq -r .headRefOid "$pr")
    verdict=$(grep -oE "$REVIEW_RE" "$comments" | awk -v h="$head" '$4 == h {v = $3} END {print v}')
    [ "$verdict" = approve ] && return 0
    lines=$(written_lines <(jq '.files' "$pr"))
    [ "$lines" -le "$MAX_WRITTEN_LINES" ] || why="$lines written lines"
    local rules n
    rules=$(jq -r '.files[].path' "$pr" | { grep -E "$OWNER_PATHS" || true; })
    if [ -n "$rules" ]; then
        n=$(wc -l <<<"$rules")
        why="${why:+$why; }changes $(head -3 <<<"$rules" | sed 's/.*/`&`/' | paste -sd, - | sed 's/,/, /g')$([ "$n" -gt 3 ] && echo " and $((n - 3)) more rule paths")"
    fi
    [ -z "$why" ] || echo "$why; no second-agent approval of its head"
}

cmd_admit() {
    local n=$1 r t
    r=$(repo); t=$(mktemp -d)
    UNATTENDED_SCRATCH+=("$BASHPID $t"); trap unattended_cleanup EXIT
    gh pr view "$n" -R "$r" --json number,headRefOid,body,labels,files > "$t/pr.json"
    gh api --paginate "repos/$r/issues/$n/comments" --jq '.[].body' > "$t/comments.txt"
    : > "$t/issues.jsonl"
    for i in $(jq -r '.body // ""' "$t/pr.json" | { grep -oiE '(fixes|closes|resolves) #[0-9]+' || true; } | grep -oE '[0-9]+' | sort -un); do
        gh issue view "$i" -R "$r" --json number,state,labels >> "$t/issues.jsonl" 2>/dev/null \
            || echo "{\"number\": $i, \"state\": \"MISSING\", \"labels\": []}" >> "$t/issues.jsonl"
    done
    jq -s . "$t/issues.jsonl" > "$t/issues.json"
    if admit_from "$t/pr.json" "$t/comments.txt" "$t/issues.json"; then
        echo "#$n is admitted: unattended, closes $(jq -r 'map("#\(.number)") | join(" ")' "$t/issues.json"), $(written_lines <(jq '.files' "$t/pr.json")) written lines, reviewed at $(jq -r .headRefOid "$t/pr.json" | cut -c1-8)"
    else
        return 1
    fi
}

cmd_label() {
    local n=$1
    cmd_admit "$n"
    gh pr edit "$n" -R "$(repo)" --add-label merge-ready >/dev/null
    echo "#$n labelled merge-ready"
}

# ---------------------------------------------------------------- pick

# Open pull requests as JSON lines {number, text}: the title and description,
# where a pull request names the issues it works on.
open_prs() { # <repo>
    gh pr list -R "$1" --state open --limit 200 --json number,body,title \
        | jq -c '.[] | {number, text: (.title + " " + (.body // ""))}'
}
# The issue numbers the pull requests on stdin name, one per line.
taken_from() {
    jq -r .text | { grep -oE '#[0-9]+' || true; } | tr -d '#' | sort -u
}
# claimed_from <issue> — the pull requests on stdin that name <issue>, as "#N".
# Exits 0 when none does: nobody is working on it yet.
claimed_from() {
    local by
    by=$(jq -r --arg n "$1" 'select(.text | test("#" + $n + "([^0-9]|$)")) | "#\(.number)"' | paste -sd' ' -)
    [ -z "$by" ] && return 0
    echo "#$1 is already named by open pull request $by"
    return 1
}
cmd_claimed() {
    local n=${1:?usage: claimed <issue>}
    open_prs "$(repo)" | claimed_from "${n#\#}"
}

# Open bug and debt issues no pull request is already working on, minus the
# ones that are decisions. Bugs before debts; within each, the oldest first —
# the agent reads the first few and takes the gravest it can finish.
cmd_pick() {
    local r t l skip
    r=$(repo); t=$(mktemp -d)
    UNATTENDED_SCRATCH+=("$BASHPID $t"); trap unattended_cleanup EXIT
    for l in $TAKE_LABELS; do
        GH_REPO="$r" "$(dirname "${BASH_SOURCE[0]}")/issues.sh" list "$l" open \
            | jq -c --arg kind "$l" '.[] | {number, title, labels, createdAt, kind: $kind}' >> "$t/all.jsonl"
    done
    # Issues an open pull request already names.
    open_prs "$r" | taken_from > "$t/taken"
    skip=$(printf '"%s",' $SKIP_LABELS); skip="[${skip%,}]"
    local kinds; kinds=$(printf '"%s",' $TAKE_LABELS); kinds="[${kinds%,}]"
    # `priority` first, then bugs before debts (TAKE_LABELS order), then the oldest.
    jq -sc --argjson skip "$skip" --argjson kinds "$kinds" --arg prio "$LABEL_PRIORITY" \
        --rawfile taken "$t/taken" '
        ($taken | split("\n") | map(select(. != ""))) as $tk
        | unique_by(.number)
        | map(select(([.labels[].name] - $skip | length) == ([.labels[].name] | length)))
        | map(select((.number | tostring) as $n | ($tk | index($n)) | not))
        | map(. + {priority: ([.labels[].name] | index($prio) != null)})
        | sort_by(.kind as $k | [(if .priority then 0 else 1 end), ($kinds | index($k)), .createdAt])[]
        | {number, kind, priority, title, areas: [.labels[].name | select(startswith("area:"))], opened: .createdAt[0:10]}' \
        "$t/all.jsonl"
}

# ---------------------------------------------------------------- digest

# red_from <runs.json> <now_epoch> — each workflow whose last finished run on
# master or on a release tag failed, with how long it has been red: since its
# first failure after its last success. Red for a day or more is a `priority`
# defect (10_unattended.md, "What the worker may take"), and the line says so.
# A pull request's branch is not master and does not count.
red_from() {
    jq -r --argjson now "$2" --argjson day "$RED_PRIORITY_HOURS" '
        map(select((.headBranch == "master" or (.headBranch | test("^v[0-9]")))
                   and (.conclusion == "success" or .conclusion == "failure")))
        | group_by(.workflowName)[] | sort_by(.createdAt)
        | select(last.conclusion == "failure")
        | (map(select(.conclusion == "success")) | last | .createdAt // "") as $ok
        | (map(select(.conclusion == "failure" and .createdAt > $ok)) | first) as $first
        | (($now - ($first.createdAt | fromdateiso8601)) / 3600) as $h
        | "- **\(.[0].workflowName)** — red for \(if $h >= 48 then "\($h / 24 | floor) days" else "\($h | floor) h" end) (since \($first.createdAt[0:16]) UTC)\(if $h >= $day then ", **over a day: a `priority` defect**" else "" end): \(last.url)"' "$1"
}

cmd_digest() {
    local hours=${1:-24} r since
    r=$(repo)
    since=$(date -u -d "-$hours hours" +%Y-%m-%dT%H:%M:%SZ)
    echo "## $(date +%Y-%m-%d) — the last $hours h"
    echo
    echo "### Merged"
    gh pr list -R "$r" --state merged --search "merged:>=$since" --limit 100 \
        --json number,title,labels --jq '.[] | "- #\(.number) \(.title)\(if ([.labels[].name] | index("unattended")) then " *(unattended)*" else "" end)"' \
        | sed '/./!d' | grep . || echo "- nothing"
    echo
    # What admission would have refused, among the merges it never saw.
    echo "### Merged without the checks admission makes"
    local t m why any_m=0
    t=$(mktemp -d)
    UNATTENDED_SCRATCH+=("$BASHPID $t"); trap unattended_cleanup EXIT
    for m in $(gh pr list -R "$r" --state merged --search "merged:>=$since" --limit 100 --json number,labels \
            --jq ".[] | select([.labels[].name] | index(\"$LABEL_UNATTENDED\") | not) | .number"); do
        gh pr view "$m" -R "$r" --json number,headRefOid,files > "$t/pr.json"
        gh api --paginate "repos/$r/issues/$m/comments" --jq '.[].body' > "$t/c.txt"
        why=$(unreviewed_from "$t/pr.json" "$t/c.txt")
        [ -z "$why" ] || { any_m=1; echo "- #$m — $why"; }
    done
    rm -rf "$t"
    [ "$any_m" = 1 ] || echo "- none"
    echo
    echo "### Decisions waiting for you"
    { gh pr list -R "$r" --state open --label "$LABEL_OWNER" --json number,title --jq '.[] | "- PR #\(.number) \(.title)"'
      # search-index-ok: the digest prints this list for a reader
      gh issue list -R "$r" --state open --label "$LABEL_OWNER" --json number,title --jq '.[] | "- #\(.number) \(.title)"'; } \
        | grep . || echo "- none"
    echo
    echo "### Unattended pull requests not admitted"
    local any=0 n out
    for n in $(gh pr list -R "$r" --state open --label "$LABEL_UNATTENDED" --json number --jq '.[].number'); do
        if ! out=$(cmd_admit "$n" 2>&1); then any=1; echo "- #$n"; sed 's/^  refused: /  - /' <<<"$out"; fi
    done
    [ "$any" = 1 ] || echo "- none"
    echo
    echo "### Red"
    local t_red; t_red=$(mktemp)
    UNATTENDED_SCRATCH+=("$BASHPID $t_red"); trap unattended_cleanup EXIT
    { gh run list -R "$r" --limit 300 --json workflowName,conclusion,createdAt,url,headBranch > "$t_red"
      red_from "$t_red" "$(date +%s)"
      # search-index-ok: the digest prints this list for a reader
      gh issue list -R "$r" --state open --search 'label:benchmark,release,checkpoint' --json number,title \
        --jq '.[] | "- #\(.number) \(.title)"'; } | grep . || echo "- nothing"
    rm -f "$t_red"
    echo
    echo "### Resources"
    if command -v sqlite3 >/dev/null && [ -f "${OPENCODE_DB:-$HOME/.local/share/opencode/opencode.db}" ]; then
        echo "- OpenRouter critics: \$$(critic_spend 1) today (cap \$$CRITIC_DAY_USD), \$$(critic_spend 7) in 7 days (cap \$$CRITIC_WEEK_USD)"
    fi
    # search-index-ok: the digest prints this count for a reader
    echo "- open \`$LABEL_PRIORITY\`: $(gh issue list -R "$r" --state open --label "$LABEL_PRIORITY" --limit 200 --json number --jq length)"
    echo
    echo "### Issues"
    local opened closed
    # search-index-ok: the digest prints this count for a reader
    opened=$(gh issue list -R "$r" --state all --search "created:>=$since" --limit 200 --json number --jq length)
    # search-index-ok: the digest prints this count for a reader
    closed=$(gh issue list -R "$r" --state closed --search "closed:>=$since" --limit 200 --json number --jq length)
    echo "- opened $opened, closed $closed"
    # search-index-ok: the digest prints this count for a reader
    echo "- open now: $(gh issue list -R "$r" --state open --label bug --limit 500 --json number --jq length) bugs, $(gh issue list -R "$r" --state open --label debt --limit 500 --json number --jq length) debts"
}

# ---------------------------------------------------------------- budget

# budget_from <five_h_pct> <week_pct> <week_resets_epoch> <now_epoch> <priority 0|1>
# The week's pace is the share of it already elapsed; unattended work may use
# (100 - OWNER_RESERVE)% of the pace, a priority item one day further.
budget_from() {
    awk -v h="$1" -v w="$2" -v reset="$3" -v now="$4" -v prio="$5" \
        -v reserve="$OWNER_RESERVE" -v hmax="$FIVE_H_START_MAX" 'BEGIN {
        week = 7 * 86400
        f = 1 - (reset - now) / week; if (f < 0) f = 0; if (f > 1) f = 1
        g = f + (prio ? 1 / 7 : 0); if (g > 1) g = 1
        cap = (100 - reserve) * g
        if (h >= hmax) { printf "stop: the 5-hour window is %d%% used (a new item starts below %d%%)\n", h, hmax; exit 1 }
        if (w > cap)   { printf "stop: the week is %d%% used, over the unattended pace of %.0f%% (%.0f%% of the week elapsed%s)\n", w, cap, 100 * f, prio ? ", one day ahead for priority" : ""; exit 1 }
        printf "go: 5-hour %d%%, week %d%% of an unattended pace of %.0f%%%s\n", h, w, cap, prio ? " (priority)" : ""
    }'
}

cmd_budget() {
    local h=${1:?usage: budget <5h%> <week%> <week-resets-at> [--priority]} w=${2:?} at=${3:?} prio=0
    [ "${4:-}" = --priority ] && prio=1
    budget_from "$h" "$w" "$(date -d "$at" +%s)" "$(date +%s)" "$prio"
}

# ---------------------------------------------------------------- slots

# Measured on the owner's machine (12 threads, 31 GB): `blz check` and
# `blz rebuild` run their suites 12-way and need more than 6 GB (a 6 GB bound
# killed the gate; it passed at 14 GB) — a HEAVY job owns the machine. A
# self-compile (0.4 GB) or a gcc -O0 link of the compiler (0.9 GB) is one
# core — a LIGHT job. So: one heavy job at a time and no light job beside it;
# light jobs on half the cores, each bounded to 3 GB. The agents themselves
# wait on the network, not the CPU; how many may WRITE at once is bounded by
# the heavy slot every one of them needs before it pushes.
slots() {
    local cores mem_gb
    cores=$(nproc)
    mem_gb=$(awk '/^MemTotal:/ {printf "%d", $2 / 1048576}' /proc/meminfo)
    LIGHT_SLOTS=$(( cores / 2 > 0 ? cores / 2 : 1 ))
    [ "$LIGHT_SLOTS" -gt $(( mem_gb / 3 )) ] && LIGHT_SLOTS=$(( mem_gb / 3 > 0 ? mem_gb / 3 : 1 ))
    HEAVY_MEM_GB=$(( mem_gb / 2 ))
    [ "$HEAVY_MEM_GB" -lt 14 ] && HEAVY_MEM_GB=$(( mem_gb - 4 ))
    WRITERS=$(( LIGHT_SLOTS / 2 > 0 ? LIGHT_SLOTS / 2 : 1 ))
}

cmd_slots() {
    slots
    echo "heavy: 1 at a time, nothing beside it, MemoryMax=${HEAVY_MEM_GB}G  (blz check, blz rebuild, blz test)"
    echo "light: $LIGHT_SLOTS at once, MemoryMax=3G each  (self-compile, gcc link, one test, graph query)"
    echo "writer agents: $WRITERS at once (each needs the heavy slot to push); read-only agents are not limited"
}

LOCK_DIR=${BLITZ_LOCK_DIR:-/tmp/blitz-unattended-locks}

cmd_run() {
    local weight=${1:?usage: run heavy|light -- <cmd...>}; shift
    [ "${1:-}" = -- ] && shift
    [ $# -gt 0 ] || { echo "run: no command" >&2; return 2; }
    slots; mkdir -p "$LOCK_DIR"
    case "$weight" in
        heavy)
            # Exclusive on the machine lock: waits for every light job to end.
            flock -x "$LOCK_DIR/machine" \
                systemd-run --user --scope -q -p "MemoryMax=${HEAVY_MEM_GB}G" -- "$@" ;;
        light)
            # A free slot, taken without waiting (-E 75 tells "slot busy" from
            # the command's own failure), then shared on the machine lock, so
            # it waits only while a heavy job runs.
            local i rc
            while :; do
                for i in $(seq 1 "$LIGHT_SLOTS"); do
                    rc=0
                    flock -n -E 75 "$LOCK_DIR/slot$i" flock -s "$LOCK_DIR/machine" \
                        systemd-run --user --scope -q -p MemoryMax=3G -- "$@" || rc=$?
                    [ "$rc" -eq 75 ] && continue
                    return "$rc"
                done
                sleep 5
            done ;;
        *) echo "run: weight is heavy or light, not '$weight'" >&2; return 2 ;;
    esac
}

# ---------------------------------------------------------------- critic

critic_spend() { # <days> — USD spent by unattended critics in the last <days>
    sqlite3 "${OPENCODE_DB:-$HOME/.local/share/opencode/opencode.db}" \
        "select printf('%.2f', coalesce(sum(cost), 0)) from session_v2 where title like '${CRITIC_PREFIX}%' and time_created > (strftime('%s','now','-$1 days') * 1000)"
}

# A brief-only critic: it reads the brief (the issue, the diff, the claim to
# attack), nothing of the live tree, in an empty directory with its output capped
# so a limited OpenRouter key does not refuse the call.
cmd_critic() {
    local title=${1:?usage: critic <title> <brief> <out> [model]} brief=${2:?} out=${3:?} model=${4:-$CRITIC_MODEL}
    local day week d id
    day=$(critic_spend 1); week=$(critic_spend 7)
    if awk -v d="$day" -v w="$week" -v dc="$CRITIC_DAY_USD" -v wc="$CRITIC_WEEK_USD" 'BEGIN { exit !(d >= dc || w >= wc) }'; then
        echo "critic: not run — unattended critics spent \$$day today (cap \$$CRITIC_DAY_USD) and \$$week this week (cap \$$CRITIC_WEEK_USD)"
        return 3
    fi
    d=$(mktemp -d); id=${model#openrouter/}
    UNATTENDED_SCRATCH+=("$BASHPID $d"); trap unattended_cleanup EXIT
    jq -n --arg m "$id" --argjson o "$CRITIC_OUTPUT_TOKENS" \
        '{provider: {openrouter: {models: {($m): {limit: {context: 1000000, output: $o}}}}}}' > "$d/opencode.json"
    cp "$brief" "$d/brief.md"
    (cd "$d" && timeout 1800 opencode run --standalone --archived --title "$CRITIC_PREFIX$title" --model "$model" \
        --file brief.md "Read brief.md. Attack the change it describes: find what is wrong, unproven or missing, each with the input that shows it. Reply with your findings only.") > "$out" 2>&1 || true
    rm -rf "$d"
    echo "critic: $model wrote $(wc -c < "$out") bytes to $out; unattended critics now \$$(critic_spend 1) today, \$$(critic_spend 7) this week"
}

# ---------------------------------------------------------------- self-test

self_test() {
    local t fails=0 head=0123456789abcdef0123456789abcdef01234567
    t=$(mktemp -d)
    UNATTENDED_SCRATCH+=("$BASHPID $t"); trap unattended_cleanup EXIT
    # A case is a pr.json, a comments file and an issues.json, and whether it is admitted.
    case_() { # <want: admit|refuse> <label> <pr-json> <comments> <issues-json>
        printf '%s' "$3" > "$t/pr.json"; printf '%s\n' "$4" > "$t/c.txt"; printf '%s' "$5" > "$t/i.json"
        local got=refuse
        admit_from "$t/pr.json" "$t/c.txt" "$t/i.json" > "$t/out" && got=admit
        if [ "$got" != "$1" ]; then echo "  self-test: '$2' should $1, did $got"; cat "$t/out"; fails=1; fi
    }
    local lab='[{"name":"unattended"}]' bug='[{"number":7,"state":"OPEN","labels":[{"name":"bug"}]}]'
    local small='[{"path":"src/codegen.blz","additions":40,"deletions":2}]'
    local ok="<!-- unattended-review: approve $head -->"
    pr() { echo "{\"number\":1,\"headRefOid\":\"$head\",\"body\":\"Fixes #7\",\"labels\":${2:-$lab},\"files\":$1}"; }
    case_ admit  "a small reviewed fix of a bug" "$(pr "$small")" "$ok" "$bug"
    case_ refuse "no Fixes" "$(pr "$small")" "$ok" '[]'
    case_ refuse "an enhancement" "$(pr "$small")" "$ok" '[{"number":7,"state":"OPEN","labels":[{"name":"bug"},{"name":"enhancement"}]}]'
    case_ refuse "a closed issue" "$(pr "$small")" "$ok" '[{"number":7,"state":"CLOSED","labels":[{"name":"debt"}]}]'
    case_ refuse "too large" "$(pr '[{"path":"src/codegen.blz","additions":1400,"deletions":200}]')" "$ok" "$bug"
    # src/cert.json is linguist-generated in this repository's .gitattributes.
    case_ admit  "large only in a generated file" "$(pr '[{"path":"src/cert.json","additions":4000,"deletions":0},{"path":"src/x.blz","additions":10,"deletions":0}]')" "$ok" "$bug"
    case_ refuse "a rule path" "$(pr '[{"path":".github/workflows/ci.yml","additions":1,"deletions":1}]')" "$ok" "$bug"
    case_ refuse "the parser" "$(pr '[{"path":"src/parser_expr.blz","additions":1,"deletions":1}]')" "$ok" "$bug"
    case_ refuse "no review" "$(pr "$small")" "" "$bug"
    case_ refuse "a review of an older head" "$(pr "$small")" "<!-- unattended-review: approve ffffffffffffffffffffffffffffffffffffffff -->" "$bug"
    case_ refuse "approval withdrawn" "$(pr "$small")" "$ok
<!-- unattended-review: request-changes $head -->" "$bug"
    case_ admit  "changes requested, then approved" "$(pr "$small")" "<!-- unattended-review: request-changes $head -->
$ok" "$bug"
    case_ refuse "not unattended" "$(pr "$small" '[]')" "$ok" "$bug"
    # The budget: a week resetting in 3.5 days is half elapsed; the unattended
    # pace is 85% of that.
    local now=1800000000 half=$((1800000000 + 302400))
    budget() { local want=$1; shift; local got=stop; budget_from "$@" >/dev/null && got=go
        [ "$got" = "$want" ] || { echo "  self-test: budget $* should $want, did $got"; fails=1; }; }
    budget go   20 40 "$half" "$now" 0      # 40% used, pace 42.5%
    budget stop 20 45 "$half" "$now" 0      # over the pace
    budget go   20 45 "$half" "$now" 1      # priority: one day ahead (54.6%)
    budget stop 60 10 "$half" "$now" 1      # the 5-hour window is the owner's
    budget stop 20 1  "$((now + 7 * 86400))" "$now" 0   # the first minute of a week: nothing yet
    budget go   20 84 "$now" "$now" 0       # the last minute: up to 85%
    # Red: the age runs from the first failure after the last success; a
    # pull request's branch and a run still going do not count.
    local now_s=1800000000
    iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
    red() { # <want-regex|-> <label> <runs-json>
        printf '%s' "$3" > "$t/runs.json"
        local out; out=$(red_from "$t/runs.json" "$now_s")
        if [ "$1" = - ]; then [ -z "$out" ] || { echo "  self-test: red '$2' should list nothing, listed: $out"; fails=1; }
        else grep -qE "$1" <<<"$out" || { echo "  self-test: red '$2' should match /$1/, was: $out"; fails=1; }; fi; }
    run() { echo "{\"workflowName\":\"$1\",\"conclusion\":\"$2\",\"createdAt\":\"$(iso $((now_s - $3 * 3600)))\",\"headBranch\":\"${4:-master}\",\"url\":\"u\"}"; }
    red 'Release.*red for 5 days.*priority' "a tag's release red since 137 h" "[$(run Release failure 137 v0.11.0),$(run Release failure 30),$(run Release success 200)]"
    red 'CI.*red for 2 h \(' "red 2 h after a success, not yet priority" "[$(run CI success 3),$(run CI failure 2)]"
    red - "green again" "[$(run CI failure 3),$(run CI success 1)]"
    red - "a pull request's branch" "[$(run CI success 5),$(run CI failure 1 agent/x)]"
    red - "a run still going" "[$(run CI success 5),$(run CI in_progress 1)]"
    # An issue an open pull request names is claimed; its number inside a
    # longer one is not.
    claim() { # <want: free|claimed> <issue> <prs-jsonl>
        local got=claimed; printf '%s\n' "$3" | claimed_from "$2" >/dev/null && got=free
        [ "$got" = "$1" ] || { echo "  self-test: claimed #$2 should be $1, was $got"; fails=1; }; }
    claim claimed 752 '{"number":755,"text":"const folding (#752) Fixes #752"}'
    claim free    752 '{"number":760,"text":"Fixes #7520 and #1752"}'
    claim free    752 ''
    claim claimed 7   '{"number":1,"text":"Fixes #7."}'
    # A merge that skipped admission is listed when it is large or changes a
    # rule and no second agent approved its head; a small one is not.
    unrev() { # <want: listed|quiet> <label> <pr-json> <comments>
        printf '%s' "$3" > "$t/pr.json"; printf '%s\n' "$4" > "$t/c.txt"
        local got=quiet; [ -n "$(unreviewed_from "$t/pr.json" "$t/c.txt")" ] && got=listed
        [ "$got" = "$1" ] || { echo "  self-test: unreviewed '$2' should be $1, was $got"; fails=1; }; }
    unrev listed "a large merge, unreviewed" "$(pr '[{"path":"src/codegen.blz","additions":1400,"deletions":200}]' '[]')" ""
    unrev listed "a rule changed, unreviewed" "$(pr '[{"path":"CLAUDE.md","additions":1,"deletions":0}]' '[]')" ""
    unrev listed "an agent rule changed, unreviewed" "$(pr '[{"path":".claude/rules/compiler.md","additions":1,"deletions":0}]' '[]')" ""
    unrev quiet  "a large merge a second agent approved" "$(pr '[{"path":"src/codegen.blz","additions":1400,"deletions":200}]' '[]')" "$ok"
    unrev quiet  "a small merge, unreviewed" "$(pr "$small" '[]')" ""
    unrev quiet  "large only in a generated file" "$(pr '[{"path":"src/cert.json","additions":4000,"deletions":0}]' '[]')" ""
    case_ refuse "a defect of the checker being replaced" "$(pr "$small")" "$ok" "${bug/\"bug\"/\"bug\"\},\{\"name\":\"swap:retires\"}"
    case_ refuse "needs the owner" "$(pr "$small" '[{"name":"unattended"},{"name":"needs-owner"}]')" "$ok" "$bug"
    # `label` calls `admit` in-process, so a cleanup trap that outlived `admit`
    # fired again when `label` returned, named a variable no longer in scope,
    # and exited 1 after the label was on. Run that call shape against a stand-in
    # `gh` (in a subshell, so the stand-ins and traps stay there) and require 0.
    # The subshell drops this function's own `t` first: bash scopes a local
    # dynamically, so a stray trap would otherwise find this `t`, delete this
    # test's directory and pass, as `label` called from the top level never can.
    local label_err="$t/label.err" label_out="$t/label.out"
    if ! (
        unset t
        repo() { echo o/r; }
        gh() {
            case "$1 $2" in
                "pr view") pr "$small" ;;
                "api --paginate") echo "$ok" ;;
                "issue view") echo '{"number":7,"state":"OPEN","labels":[{"name":"bug"}]}' ;;
                "pr edit") ;;
                *) return 1 ;;
            esac
        }
        cmd_label 1
    ) > "$label_out" 2> "$label_err" || ! grep -q '^#1 is admitted' "$label_out"; then
        echo "  self-test: 'label' of an admitted PR should admit it and exit 0, did not:"; cat "$label_out" "$label_err"; fails=1
    fi
    return $fails
}

case "${1:-}" in
    pick)        cmd_pick ;;
    claimed)     cmd_claimed "${2:-}" ;;
    admit)       cmd_admit "${2:?usage: unattended.sh admit <pr>}" ;;
    label)       cmd_label "${2:?usage: unattended.sh label <pr>}" ;;
    digest)      cmd_digest "${2:-24}" ;;
    budget)      shift; cmd_budget "$@" ;;
    slots)       cmd_slots ;;
    run)         shift; cmd_run "$@" ;;
    critic)      shift; cmd_critic "$@" ;;
    --self-test) self_test && echo "✓ unattended self-test: each admission and budget rule refuses its violation; a reviewed small fix within the pace is admitted" ;;
     *) sed -n '3,32p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
