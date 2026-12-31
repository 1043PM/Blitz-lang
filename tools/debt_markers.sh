#!/usr/bin/env bash
#
# THE DEBT MARKERS — the one definition of an open debt, read by `blz
# lint-docs` (--check) and by .github/scripts/debt_sync.sh (--sites), which
# mirrors the markers onto GitHub issues.
#
# WHAT A MARKER IS. `DEBT(<slug>):` — the colon form — anywhere in a tracked
# file that is code: not under docs/ and not Markdown. It is usually a comment
# at the site (`// DEBT(<slug>): …`, `# DEBT(<slug>): …`), but it may follow other text on
# the comment's line or sit in a `@doc` string, and it may be in any directory
# — rosetta/'s rejects carry them too. Two narrower readings used to coexist:
# lint-docs counted every mention in src/ std/ lib/ docs/ (so the ROADMAP entry
# itself was a "marker" and answered itself), and debt_sync.sh only a comment
# that STARTS with the marker in src/ std/ lib/ tools/ bin/ blitz.sh, so four
# open debts — two markers mid-comment, one in rosetta/, one after a sentence —
# had no issue. A mention without the colon ("DEBT(x) has the numbers") is
# prose, and a docs mention is never a marker.
#
# WHAT IS CHECKED (--check), both ways round:
#   - every marker's slug has an entry under ROADMAP's `## Open debts`
#     (a line starting "- `DEBT(<slug>)`"): what closing it takes is recorded;
#   - every such entry names a slug some marker carries: an entry no marker
#     answers describes a debt the code no longer has — a closed entry a merge
#     brought back, say — and would keep reporting it open (#835).
# A slug merely NAMED in src/ std/ lib/ or docs/ must be in ROADMAP somewhere
# (open, or under "Closed slugs still named in the tree"): a promise made in
# prose is held to a record too.
#
# Usage (from anywhere in the repository):
#   tools/debt_markers.sh --sites       <file>:<line>:DEBT(<slug>):, one per marker
#   tools/debt_markers.sh --check       the three rules above
#   tools/debt_markers.sh --self-test   each rule fails on the tree that breaks it
# DEBT_ROOT names another repository to read (the self-test's).
set -euo pipefail

ROOT="${DEBT_ROOT:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
# Every scratch file of a run is under SCRATCH, removed when the script ends.
SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/blitz_debt_markers.XXXXXX")
trap 'rm -rf "$SCRATCH"' EXIT
ROADMAP_REL="docs/ai/ROADMAP.md"

sites() {
    git -C "$ROOT" ls-files -z \
        | grep -zvE '^docs/|\.md$' \
        | (cd "$ROOT" && xargs -0 -r grep -nHoE 'DEBT\([a-z0-9-]+\):' 2>/dev/null) || true
}

marker_slugs() { sites | sed -E 's/.*DEBT\(([a-z0-9-]+)\):$/\1/' | sort -u; }

open_entries() {
    awk '/^## Open debts/ { f = 1; next } /^## / { f = 0 } f' "$ROOT/$ROADMAP_REL" \
        | sed -nE 's/^- `DEBT\(([a-z0-9-]+)\)`.*/\1/p' | sort -u
}

mentions() {
    local d
    for d in src std lib docs; do
        [ -d "$ROOT/$d" ] && grep -rhoE 'DEBT\([a-z0-9-]+\)' "$ROOT/$d" 2>/dev/null
    done | sed -E 's/DEBT\((.*)\)/\1/' | sort -u || true
}

# EVIDENCE(readme-debt-markers): a marker with no entry and an entry with no marker both fail
# EVIDENCE(roadmap-debts): each debt marked in the code has its entry in the list, and no entry is without one
check() {
    local fail=0 s
    [ -f "$ROOT/$ROADMAP_REL" ] || { echo "✗ debt markers: no $ROADMAP_REL"; return 1; }
    local markers open
    markers=$(marker_slugs); open=$(open_entries)
    local all_sites; all_sites=$(sites)
    local no_entry no_marker unrecorded=''
    no_entry=$(comm -23 <(printf '%s\n' "$markers" | sed '/^$/d') <(printf '%s\n' "$open" | sed '/^$/d'))
    no_marker=$(comm -13 <(printf '%s\n' "$markers" | sed '/^$/d') <(printf '%s\n' "$open" | sed '/^$/d'))
    while IFS= read -r s; do
        [ -n "$s" ] || continue
        grep -qF "DEBT($s)" "$ROOT/$ROADMAP_REL" || unrecorded+="$s"$'\n'
    done < <(mentions)
    if [ -n "$no_entry" ]; then
        echo -e "\033[31m✗ DEBT markers with no entry under ROADMAP's \"## Open debts\":\033[0m"
        while IFS= read -r s; do
            echo -e "\033[31m    DEBT($s) — add an entry naming what closing it takes to $ROADMAP_REL\033[0m"
            grep -F "DEBT($s):" <<< "$all_sites" | sed -n '1,3s/^/      at /p'
        done <<< "$no_entry"
        fail=1
    fi
    if [ -n "$no_marker" ]; then
        echo -e "\033[31m✗ \"## Open debts\" entries no DEBT(<slug>): marker in the code answers:\033[0m"
        while IFS= read -r s; do
            echo -e "\033[31m    DEBT($s) — the debt is closed: delete its entry (or restore the marker at its site)\033[0m"
        done <<< "$no_marker"
        fail=1
    fi
    if [ -n "$unrecorded" ]; then
        echo -e "\033[31m✗ DEBT slugs named in src/ std/ lib/ or docs/ that ROADMAP does not record:\033[0m"
        while IFS= read -r s; do
            [ -n "$s" ] || continue
            echo -e "\033[31m    DEBT($s) — record it in $ROADMAP_REL (open, or under the closed slugs still named)\033[0m"
        done <<< "$unrecorded"
        fail=1
    fi
    [ "$fail" = 0 ] && echo "✓ debt markers: $(printf '%s\n' "$markers" | sed '/^$/d' | wc -l | tr -d ' ') open debts, each a marker in the code and an entry under ROADMAP's \"## Open debts\""
    return "$fail"
}

self_test() {
    local bad=0 out
    local t="$SCRATCH/repo"
    g() { git -C "$t" -c user.name=st -c user.email=st@localhost -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
    git init -q "$t"
    mkdir -p "$t/src" "$t/docs/ai" "$t/rosetta/r"
    # Markers written through %s, so this file carries none of its own.
    printf 'fn a()\n    // DEBT(%s): first.\nend\n' alpha > "$t/src/a.blz"
    printf 'fn b()\n    // a sentence first. DEBT(%s): mid-comment.\nend\n' beta > "$t/src/b.blz"
    printf '// DEBT(%s): in a rosetta reject.\n' gamma > "$t/rosetta/r/x_bad.blz"
    roadmap() {  # <open slugs...>: the ROADMAP with those entries, and one closed slug still named
        { printf '# Roadmap\n\n## Open debts\n\n'
          local s; for s in "$@"; do printf -- '- `DEBT(%s)` (`src/x.blz`): what. Closing it: how.\n' "$s"; done
          printf '\n## Closed slugs still named in the tree\n\n- `DEBT(%s)` — closed.\n' delta
        } > "$t/docs/ai/ROADMAP.md"
    }
    printf 'The closed DEBT(%s) is named here, and so is the open DEBT(%s).\n' delta alpha > "$t/docs/ai/NOTES.md"
    roadmap alpha beta gamma
    g add -A; g commit -qm base
    expect() {  # <want 0|1> <label> [pattern]
        local rc=0
        out=$(DEBT_ROOT="$t" bash "${BASH_SOURCE[0]}" --check 2>&1) || rc=$?
        if [ "$1" = 0 ] && [ "$rc" != 0 ]; then echo "✗ debt markers self-test: $2 failed: $out"; bad=1; fi
        if [ "$1" = 1 ] && [ "$rc" = 0 ]; then echo "✗ debt markers self-test: $2 passed"; bad=1; fi
        if [ -n "${3:-}" ] && ! grep -qF "$3" <<< "$out"; then echo "✗ debt markers self-test: $2 did not name $3: $out"; bad=1; fi
    }
    # 1. Three markers — a comment's start, mid-comment, a rosetta reject — each with an entry.
    expect 0 "three markers, each with its open entry"
    # 2. A closed entry brought back (the #835 shape): an open entry no marker answers.
    roadmap alpha beta gamma delta
    expect 1 "a closed debt's entry re-added under Open debts" "DEBT(delta)"
    # 3. A docs mention is no marker: the entry's own text, and a note, do not answer it.
    roadmap alpha beta gamma epsilon
    printf 'See DEBT(%s): it is described here.\n' epsilon >> "$t/docs/ai/NOTES.md"
    expect 1 "an open entry only docs mention" "DEBT(epsilon)"
    # 4. A marker with no open entry: named only among the closed slugs.
    roadmap alpha beta
    expect 1 "a rosetta marker whose entry is only among the closed slugs" "DEBT(gamma)"
    # 5. A slug named in docs/ that ROADMAP does not record at all.
    roadmap alpha beta gamma
    printf 'A promise: DEBT(%s).\n' zeta >> "$t/docs/ai/NOTES.md"
    expect 1 "a slug docs name that ROADMAP does not record" "DEBT(zeta)"
    [ "$bad" = 0 ] && echo "✅ debt markers self-test: a marker mid-comment and in rosetta/ counts, a closed entry brought back fails, a docs mention is no marker, a marker with no open entry and an unrecorded slug fail"
    return "$bad"
}

case "${1:-}" in
    --sites) sites ;;
    --check) check ;;
    --self-test) self_test ;;
    *) sed -n '/^# Usage/,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//' >&2; exit 2 ;;
esac
