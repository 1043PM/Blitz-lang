#!/usr/bin/env bash
#
# The repository's own issues, for a script that creates, closes, comments on or
# picks an issue because of what the answer says.
#
# WHY. `gh issue list` with `--label` or `--search` asks GitHub's search index, and
# the index can leave an issue out: on 2026-12-31 it did not list #2408 for almost
# three hours while the issue was open and labelled `debt`. A script that reads
# "not listed" as "there is none" opens a second one. This reads the issues where
# they are kept (REST `repos/<r>/issues`), and tools/lint_gate_workflows.sh W16
# holds .github/ to it.
#
# REST, not GraphQL: `gh api --paginate` follows its pages with no query text and
# no cursor to carry, and every gh that the runner image can hold does it. It
# lists pull requests among the issues; they are left out here.
#
# Usage:
#   issues.sh list <label> <open|closed|all>
#       every such issue, newest first, as one JSON array of
#       {number, title, state: OPEN|CLOSED, body, labels: [{name}], createdAt}
#   issues.sh find <label> [<words>]
#       the number of the newest open issue with that label whose title has each
#       of the words (whole words, in any case); nothing when there is none
#
# A read that fails, or that answers something else than pages of issues, exits
# non-zero and prints nothing: it is never "there is none".
#
# The repository is $GH_REPO, or $GITHUB_REPOSITORY, or the checkout's.
set -euo pipefail

usage() { sed -n '/^# Usage:/,/^$/s/^# \{0,1\}//p' "$0" >&2; exit 2; }

read_issues() { # <label> <state>
    local repo pages label
    repo=${GH_REPO:-${GITHUB_REPOSITORY:-}}
    [ -n "$repo" ] || repo=$(gh repo view --json nameWithOwner -q .nameWithOwner)
    label=$(jq -rn --arg l "$1" '$l | @uri')
    # Oldest first while the pages are read: an issue opened meanwhile goes to the end
    # and moves no other one across a page's edge.
    pages=$(gh api --paginate "repos/$repo/issues?labels=$label&state=$2&sort=created&direction=asc&per_page=100") \
        || { echo "issues.sh: the issues of $repo labelled '$1' could not be read" >&2; return 1; }
    jq -s 'if length > 0 and all(.[]; type == "array") then add else error("not pages of issues") end
        | map(select(has("pull_request") | not)
              | {number, title, state: (.state | ascii_upcase), body: (.body // ""),
                 labels: [.labels[] | {name}], createdAt: .created_at})
        | unique_by(.number) | reverse' <<<"$pages" \
        || { echo "issues.sh: the answer for the issues of $repo labelled '$1' is not pages of issues" >&2; return 1; }
}

case "${1:-}" in
    list)
        [ $# -eq 3 ] || usage
        case "$3" in open|closed|all) ;; *) usage ;; esac
        read_issues "$2" "$3"
        ;;
    find)
        [ $# -eq 2 ] || [ $# -eq 3 ] || usage
        # Words that are all punctuation would ask for any issue at all.
        [ $# -eq 2 ] || [[ "$3" =~ [[:alnum:]] ]] || { echo "issues.sh: '$3' holds no word to find a title by" >&2; exit 2; }
        issues=$(read_issues "$2" open)
        jq -r --arg want "${3:-}" '
            def words: ascii_downcase | [splits("\\s+") | sub("^[[:punct:]]+"; "") | sub("[[:punct:]]+$"; "") | select(. != "")];
            ($want | words) as $w
            | [.[] | select(($w - (.title | words)) == [])][0].number // empty' <<<"$issues"
        ;;
    *) usage ;;
esac
