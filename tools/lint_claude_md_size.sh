#!/usr/bin/env bash
# lint_claude_md_size.sh — CLAUDE.md is loaded into every agent session and every
# subagent, so its size is a cost every session pays. This holds it under the
# budget in tools/claude_md_budget.txt, HARD-failing (a WARN is a rule kept in
# prose, which Golden Rule #8 bans).
#
# What is counted is what the agent harness loads: CLAUDE.md plus every file it
# imports with an `@path` line — discovered by parsing those lines, never from a
# list, so splitting the file into imports cannot dodge the budget. A rule in
# .claude/rules/ whose frontmatter has no `paths:` loads at launch exactly like
# CLAUDE.md, so it counts too; one with `paths:` is read on demand and does not.
#
# The budget is a ratchet (R75 §6): adding a sentence means
# removing one, or raising the number in a commit that says why.
#
#   tools/lint_claude_md_size.sh [repo-root]
#   tools/lint_claude_md_size.sh --self-test   # proves it fails on an inflated copy
set -u

has_paths() {   # <rule.md> -> 0 iff its frontmatter names at least one path
    awk 'NR==1 { if ($0 != "---") exit; next }
         $0 == "---" { exit }
         /^paths:[[:space:]]*(#.*)?$/ { inlist=1; next }
         /^paths:[[:space:]]*\[?[^][[:space:]]/ { ok=1 }
         inlist && /^[[:space:]]*-[[:space:]]*[^[:space:]]/ { ok=1 }
         /^[^[:space:]-]/ { inlist=0 }
         END { exit !ok }' "$1"
}

measure() {     # <root> -> total bytes of CLAUDE.md + its @-imports + the unscoped rules
    local root="$1" total f
    total=$(wc -c < "$root/CLAUDE.md")
    while IFS= read -r f; do
        [ -f "$root/$f" ] && total=$(( total + $(wc -c < "$root/$f") ))
    done < <(grep -oE '^@[^[:space:]]+' "$root/CLAUDE.md" | sed 's/^@//' | sort -u)
    if [ -d "$root/.claude/rules" ]; then
        while IFS= read -r f; do
            has_paths "$f" || total=$(( total + $(wc -c < "$f") ))
        done < <(find "$root/.claude/rules" -name '*.md' -type f)
    fi
    echo "$total"
}

# The budget is read by the one function every budget gate and the ratchet
# hook read it through (tools/hooks/ratchet_values.py --budget), so the line
# this gate reads is the line a raise is compared on.
READER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hooks/ratchet_values.py"
budget() {      # <root> -> the one integer in the budget file; fails, saying why, without one
    python3 "$READER" --budget "$1/tools/claude_md_budget.txt" --int
}

check() {
    local root="$1" size cap
    if ! cap=$(budget "$root"); then
        echo -e "\033[31m✗ tools/claude_md_budget.txt holds no byte budget\033[0m"; return 1
    fi
    size=$(measure "$root")
    if [ "$size" -gt "$cap" ]; then
        echo -e "\033[31m✗ CLAUDE.md (+ @-imports, unscoped rules) is $size bytes, over its budget of $cap (tools/claude_md_budget.txt).\033[0m"
        echo "  Every session loads it. Put the detail where it is read on demand — an idiom's body in its"
        echo "  docs/ai section, what only some paths need in a .claude/rules file with paths:, history in ROADMAP/research — or raise the budget in a commit that says why."
        return 1
    fi
    echo -e "\033[32m✅ CLAUDE.md (+ @-imports, unscoped rules): $size of $cap bytes.\033[0m"
}

if [ "${1:-}" = "--self-test" ]; then
    root="$(cd "$(dirname "$0")/.." && pwd)"
    tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
    mkdir -p "$tmp/tools" "$tmp/docs"
    cp "$root/tools/claude_md_budget.txt" "$tmp/tools/"
    cp "$root/CLAUDE.md" "$tmp/CLAUDE.md"
    check "$tmp" >/dev/null || { echo "✗ self-test: the unmodified tree should pass"; exit 1; }
    # An inflated IMPORT, not an inflated file: the budget must see through `@`.
    head -c 4096 /dev/zero | tr '\0' x > "$tmp/docs/extra.md"
    echo "@docs/extra.md" >> "$tmp/CLAUDE.md"
    if check "$tmp" >/dev/null; then echo "✗ self-test: an over-budget @-import passed"; exit 1; fi
    # The same bytes as a rule: scoped, they load on demand; unscoped, at launch.
    cp "$root/CLAUDE.md" "$tmp/CLAUDE.md"; mkdir -p "$tmp/.claude/rules"
    { printf -- '---\npaths:\n  - "src/**"\n---\n'; cat "$tmp/docs/extra.md"; } > "$tmp/.claude/rules/r.md"
    check "$tmp" >/dev/null || { echo "✗ self-test: a path-scoped rule was counted"; exit 1; }
    for front in '' '---\npaths:\n---\n' '---\npaths: []\n---\n' '---\ndescription: x\n---\npaths:\n  - "src/**"\n'; do
        { printf -- "$front"; cat "$tmp/docs/extra.md"; } > "$tmp/.claude/rules/r.md"
        if check "$tmp" >/dev/null; then echo "✗ self-test: an over-budget rule with no path passed ('$front')"; exit 1; fi
    done
    echo "✅ lint_claude_md_size self-test: an over-budget @-import and an over-budget unscoped rule fail"
    exit 0
fi

check "${1:-$(cd "$(dirname "$0")/.." && pwd)}"
