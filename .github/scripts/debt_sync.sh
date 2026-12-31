#!/usr/bin/env bash
#
# Mirror the open `// DEBT(<slug>):` markers onto GitHub issues.
#
# SOURCE OF TRUTH. A debt is OPEN exactly while a `DEBT(<slug>):` marker (the
# colon form, at the site) exists in code — tools/debt_markers.sh defines it,
# and `lint-docs` holds ROADMAP's "## Open debts" to the same set, both ways. Prose mentions without the colon ("DEBT(x), since CLOSED")
# are history, not markers. Issues are a PROJECTION: this script is the only
# writer of their bodies and states, so an issue can never say a debt is open
# after its marker is gone, or be missing while one exists.
#
#   marker present, no issue   -> open an issue, label `debt`
#   marker present, issue open -> refresh the body (sites move)
#   marker present, issue closed -> reopen it: the debt came back
#   no marker, issue open      -> close it, naming the commit
#
# Usage:  .github/scripts/debt_sync.sh [--dry-run]
#         .github/scripts/debt_sync.sh --slugs    the debts it would mirror, and no more
#                                                 (`lint-docs` holds them to the markers)
# Needs `gh` authenticated with issues write, run from the repository root.
set -euo pipefail

# file:line:marker, one per site, in whatever directory — tools/debt_markers.sh is
# the definition of a marker that `lint-docs` holds ROADMAP to, and nothing is left
# out of it here: a debt with an entry and no issue is a debt nobody lists.
sites=$(tools/debt_markers.sh --sites)
slugs=$(printf '%s\n' "$sites" | grep -oE 'DEBT\([a-z0-9-]+\)' | sed -E 's/DEBT\((.*)\)/\1/' | sort -u || true)
if [ "${1:-}" = "--slugs" ]; then printf '%s\n' "$slugs"; exit 0; fi

DRY=false
[ "${1:-}" = "--dry-run" ] && DRY=true

repo="${GITHUB_REPOSITORY:-$(gh repo view --json nameWithOwner -q .nameWithOwner)}"
sha=$(git rev-parse HEAD)
short=$(git rev-parse --short HEAD)
blob="https://github.com/$repo/blob/$sha"

run() { if $DRY; then echo "DRY: $*"; else "$@"; fi; }

# The marker comment block at one site: the marker line and the comment lines
# that continue it, up to 25.
marker_text() {
    local file="$1" line="$2"
    awk -v start="$line" '
        NR < start { next }
        NR == start { print; if (!match($0, /(\/\/|#)/)) exit; prefix = substr($0, RSTART, RLENGTH); n = 1; next }
        {
            t = $0; sub(/^[[:space:]]+/, "", t)
            if (index(t, prefix) != 1 || n >= 25) exit
            print; n++
        }' "$file" | sed -E 's/^[[:space:]]+//'
}

body_for() {
    local slug="$1" first="" roadmap_line
    echo "<!-- debt-sync: generated from the \`DEBT($slug):\` markers. This body is rewritten on every push to master; discuss in comments. -->"
    echo "**Open while a \`// DEBT($slug):\` marker exists at a site.** Removing the last marker closes this issue automatically; closing it by hand does not close the debt."
    echo
    echo "### Sites (at \`$short\`)"
    while IFS= read -r s; do
        [ -n "$s" ] || continue
        local f="${s%%:*}" rest="${s#*:}"; local l="${rest%%:*}"
        echo "- [\`$f:$l\`]($blob/$f#L$l)"
        [ -n "$first" ] || first="$f:$l"
    done < <(printf '%s\n' "$sites" | grep -F "DEBT($slug):")
    echo
    echo "### Marker (\`$first\`)"
    echo '```'
    marker_text "${first%%:*}" "${first##*:}"
    echo '```'
    roadmap_line=$(grep -m1 -nF "DEBT($slug)" docs/ai/ROADMAP.md | cut -d: -f1 || true)
    echo
    if [ -n "$roadmap_line" ]; then
        echo "### What closing it takes"
        echo "[\`docs/ai/ROADMAP.md:$roadmap_line\`]($blob/docs/ai/ROADMAP.md#L$roadmap_line) — the entry \`lint-docs\` requires for this slug."
    else
        echo "### ⚠️ No ROADMAP entry"
        echo "\`lint-docs\` should have failed on this slug."
    fi
}

run gh label create debt --repo "$repo" --color B60205 \
    --description "A deliberate limitation recorded with a DEBT(<slug>) marker" 2>/dev/null || true

# Every one of them, from where they are kept: a debt that the search index leaves
# out would be opened a second time (issues.sh).
issues=$(GH_REPO="$repo" "$(dirname "$0")/issues.sh" list debt all)

for slug in $slugs; do
    title="DEBT($slug)"
    body=$(body_for "$slug")
    num=$(jq -r --arg t "$title" '[.[] | select(.title == $t)][0].number // empty' <<<"$issues")
    if [ -z "$num" ]; then
        echo "open   $title"
        run gh issue create --repo "$repo" --title "$title" --label debt --body "$body" >/dev/null
        continue
    fi
    state=$(jq -r --arg t "$title" '[.[] | select(.title == $t)][0].state' <<<"$issues")
    old=$(jq -r --arg t "$title" '[.[] | select(.title == $t)][0].body' <<<"$issues")
    if [ "$state" = "CLOSED" ]; then
        echo "reopen $title (#$num)"
        run gh issue reopen "$num" --repo "$repo" --comment "A \`DEBT($slug):\` marker is back at \`$short\` — reopened by debt-sync." >/dev/null
    fi
    if [ "$old" != "$body" ]; then
        echo "update $title (#$num)"
        run gh issue edit "$num" --repo "$repo" --body "$body" >/dev/null
    fi
done

# Close every open debt issue whose slug no longer has a marker.
while IFS=$'\t' read -r num title; do
    [ -n "$num" ] || continue
    slug=$(sed -E 's/^DEBT\((.*)\)$/\1/' <<<"$title")
    if ! grep -qxF "$slug" <<<"$slugs"; then
        echo "close  $title (#$num)"
        run gh issue close "$num" --repo "$repo" --reason completed \
            --comment "No \`DEBT($slug):\` marker remains at \`$short\` — closed by debt-sync. The ROADMAP entry records how it was closed." >/dev/null
    fi
done < <(jq -r '.[] | select(.state == "OPEN") | select(.title | test("^DEBT\\([a-z0-9-]+\\)$")) | "\(.number)\t\(.title)"' <<<"$issues")
