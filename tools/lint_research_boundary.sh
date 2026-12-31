#!/usr/bin/env bash
#
# THE LANGUAGE'S REPOSITORY HOLDS THE LANGUAGE — the gate on what moved out (#483).
#
# THE RULE. This repository holds what compiles Blitz and what an agent writing
# Blitz reads. Evidence ABOUT Blitz — research notes, vision documents, specs,
# experiments and their recorded output, the project's history — lives in
# 1043PM/blitz-research, and is cited here by identifier: R<NN> for a research
# note, V<NN> for a vision document (docs/ai/AGENT_WORKFLOW.md §2.5 says where
# each resolves).
#
# WHY A GATE. Writing a research note into docs/ai/research/ was, until the
# split, part of an agent's normal work; a rule kept only in prose is undone by
# the next session that remembers the old habit. So two things fail here:
#   1. a file under a moved path — tracked, or untracked and not ignored, so a
#      note fails `blz check` before anyone runs `git add`;
#   2. a citation written as a path into a moved directory (`research/73`,
#      `docs/ai/vision/12_x.md`, `SESSION_HANDOFF.md`): it names a file this
#      tree does not have. A line that names the research repository
#      (`blitz-research`) says where the path resolves, and is admitted.
#
# A gate's input stays here, whatever directory it sits in: the AI-audit
# prompts and reference answers `classify.sh --refs` grades, the weakening set
# test/api_test_weakening_set.sh runs, and the authoring repair set and
# reference answers the shipped-.blz gate compiles (STAYS below).
#
# Usage:
#   tools/lint_research_boundary.sh [repo]
#   tools/lint_research_boundary.sh --self-test
set -uo pipefail

MOVED=(
    docs/ai/research/
    docs/ai/vision/
    docs/ai/specs/
    docs/ai/SESSION_HANDOFF.md
    benchmark/ai_audit/responses/
    benchmark/ai_audit/run_other_ai.sh
    benchmark/ai_authoring/
    benchmark/claude_md_pilot/
    benchmark/session_errors/
    benchmark/silent_defects/
    tools/lint_research_numbers.sh
    tools/research_number_legacy.txt
    test/api_test_agy_baseline.sh
)
STAYS=(
    benchmark/ai_authoring/weakening/
    benchmark/ai_authoring/repair/
    benchmark/ai_authoring/ref/
)
# A path-form citation of a moved document. The character before `research/`
# or `vision/` must not continue a name, so `blitz-research/` is not one.
CITE='(^|[^A-Za-z0-9_-])(((\.\./)*(docs/ai/)?(research|vision)/(g?[0-9]))|docs/ai/(research|vision|specs)/|SESSION_HANDOFF\.md)'
SELF='tools/lint_research_boundary.sh'

# Prints one line per file under a moved path. $1 = repository.
moved_paths() {
    local f m s keep
    while IFS= read -r -d '' f; do
        for m in "${MOVED[@]}"; do
            case "$f" in
                "$m"*)
                    keep=0
                    for s in "${STAYS[@]}"; do case "$f" in "$s"*) keep=1 ;; esac; done
                    [ "$keep" = 1 ] || echo "$f"
                    break ;;
            esac
        done
    done < <(git -C "$1" ls-files -z --cached --others --exclude-standard)
}

# Prints file:line:text for each path-form citation. $1 = repository.
path_citations() {
    git -C "$1" grep -nIE --untracked "$CITE" -- ":!$SELF" 2>/dev/null | grep -v 'blitz-research' || true
}

# EVIDENCE(index-research): a research note or vision document written here, or cited by a path, fails the build
check() {
    local repo="$1" out rc=0
    out="$(moved_paths "$repo")"
    if [ -n "$out" ]; then
        echo "✗ lint_research_boundary: these paths moved to 1043PM/blitz-research (#483):" >&2
        printf '    %s\n' $out >&2
        echo "  A research note, vision document, spec or experiment goes to that repository and is" >&2
        echo "  cited here as R<NN> / V<NN> — docs/ai/AGENT_WORKFLOW.md §2.5." >&2
        rc=1
    fi
    out="$(path_citations "$repo")"
    if [ -n "$out" ]; then
        echo "✗ lint_research_boundary: a citation names a moved document by its path:" >&2
        printf '%s\n' "$out" | sed -n '1,20s/^/    /p' >&2
        echo "  Write its identifier instead — research/73 §3.3 is R73 §3.3, vision/12 is V12" >&2
        echo "  (docs/ai/AGENT_WORKFLOW.md §2.5)." >&2
        rc=1
    fi
    return "$rc"
}

if [ "${1:-}" = "--self-test" ]; then
    T="$(mktemp -d)"
    trap 'rm -rf "$T"' EXIT
    git -C "$T" init -q
    mkdir -p "$T/docs/ai" "$T/benchmark/ai_authoring/weakening" "$T/src"
    printf 'The rule is R73 §3.3, measured in V12.\n' > "$T/docs/ai/A.md"
    printf 'w\n' > "$T/benchmark/ai_authoring/weakening/check.py"
    printf 'R73 resolves to docs/ai/research/73_* in 1043PM/blitz-research.\n' > "$T/docs/ai/B.md"
    git -C "$T" add -A
    fails() { # name, expected (0 admitted / 1 reported)
        local rc=0
        check "$T" > /dev/null 2>&1 || rc=1
        if [ "$rc" != "$2" ]; then
            echo "✗ lint_research_boundary self-test: $1 — expected rc=$2, got rc=$rc" >&2
            exit 1
        fi
    }
    fails "an identifier, a kept gate input and a resolution line are admitted" 0
    mkdir -p "$T/docs/ai/research"
    printf 'x\n' > "$T/docs/ai/research/107_topic__measured__2026-11-15.md"
    fails "an untracked note under docs/ai/research/ is reported" 1
    rm -rf "$T/docs/ai/research"
    printf 'p\n' > "$T/benchmark/ai_authoring/run.py"
    fails "an experiment beside the kept weakening set is reported" 1
    rm -f "$T/benchmark/ai_authoring/run.py"
    printf '// the arena rule (research/73 D1)\n' > "$T/src/a.blz"
    fails "a short path citation is reported" 1
    printf '// see docs/ai/vision/12_self_verification.md\n' > "$T/src/a.blz"
    fails "a full path citation is reported" 1
    printf '// see [the note](../research/66_imports.md)\n' > "$T/src/a.blz"
    fails "a relative link is reported" 1
    printf '// read SESSION_HANDOFF.md first\n' > "$T/src/a.blz"
    fails "the session handoff is reported" 1
    rm -f "$T/src/a.blz"
    fails "the tree is admitted again once the hits are gone" 0
    echo "✅ lint_research_boundary self-test: moved paths and path citations are reported; identifiers, kept gate inputs and resolution lines are admitted"
    exit 0
fi

REPO="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
check "$REPO"
