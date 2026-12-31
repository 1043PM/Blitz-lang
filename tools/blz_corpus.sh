#!/usr/bin/env bash
#
# THE REPO'S OWN BLITZ — one definition, read by every gate that has to answer
# "which .blz files are ours".
#
# WHY THIS FILE EXISTS. A gate whose scope is a hand-written directory list is
# a gate that goes quiet outside it, and this repo has reopened that hole three
# times: the GR#6 spelling scan read src/ + std/ and missed 430 call sites in
# test/ and examples/; widening it to four named directories still missed 28 in
# dogfood/, benchmark/ and tools/ (cf3c77f); and the shipped-.blz gate shipped
# twice as a glob that let demo.blz and two benchmarks rot.
#
# cf3c77f fixed the spelling scan by pointing it at the shipped-.blz gate's
# predicate, and its comment says so: "One definition of 'this repo's own
# Blitz', two gates reading it, so neither can drift from the other again."
# That was not true. The exclusion list was WRITTEN OUT TWICE in blitz.sh, at
# two call sites ~700 lines apart, identical but for three paths — so the two
# gates each had their own copy of the definition and nothing bound them. Two
# derivations of one fact is the defect shape this repo ships most after a
# missing check; it does not stop being that because both copies are currently
# right. Now there is one, here, and blitz.sh and tools/ read it.
#
# WHAT "OURS" MEANS. A file git would commit: tracked, or untracked and not
# ignored — `git ls-files --cached --others --exclude-standard`. A NEW example
# is gated before anyone runs `git add` (it is untracked, not ignored), while
# the scratch an author or an agent drops into an ignored directory is not
# source at all: a probe left in build/ used to be compiled by `blz check`, and
# failed it, as if it were a shipped program. .gitignore is where the repo
# already says what is not source, so it is read rather than restated here —
# build/, and whatever is ignored next, without an entry in this file. Outside
# a git checkout (a `git archive` copy has no .git) the fallback walks the tree
# and skips build/, the one ignored directory the toolchain itself writes into.
#
# THE EXCLUSIONS, and why each is a property rather than a preference:
#   .git .blitz .claude   VCS and package internals — not authored Blitz.
#   benchmark/autofix/*   RECORDED model output: what some model wrote on some
#                         date, its errors included; editing it to satisfy a
#                         gate destroys the evidence, which is the same reason
#                         `<!-- archival-banner -->` exempts an archival doc.
#                         It is not skipped UNCHECKED: it is held to its own
#                         claim instead — it fails exactly where its
#                         `// ERROR N:` markers say, and builds and runs once
#                         they are fixed (test/api_test_autofix_corpus.sh).
#                         The rest of the recorded model output — the audit
#                         responses, the authoring runs and probes, the
#                         experiments' cells — is in the research repository
#                         (docs/ai/AGENT_WORKFLOW.md §2.5), and
#                         tools/lint_research_boundary.sh keeps it there.
#
# And in `outside-harness` only, because it is a statement about COMPILATION:
#   benchmark/ai_audit/ref/*
#                         one reference answer per audit prompt, authored here in
#                         the current language — so they are ours, unlike the
#                         responses beside them, and belong in `all`.
#                         `classify.sh --refs` (inside `blz check`) compiles, RUNS
#                         and diffs each against its prompt's expected output.
#   tools/dangle_scan/*   the dangling-pointer scan's fixtures: each plants a
#                         pointer kept past its arena's free — a use-after-free
#                         the lifetime checker is right to reject — or is the
#                         control of one. `tools/dangle_scan.sh --self-test`
#                         (inside `blz check`) compiles each with the lifetime
#                         family ablated, runs it under two layouts and requires
#                         its pointer kept, or its control clean.
#   tools/lc_model_word/* the programs that say what the word `unkept` answers for in the
#                         lifetime model. More than half are programs the lifetime
#                         checker is right to refuse. `tools/lc_model_gate.py` (inside
#                         `blz check`) asks it of each, builds and runs each, and
#                         holds it to its row in CASES.
#   tools/lc_model_door/* the programs whose walks by the lifetime model are made again from
#                         their notes. Most are refused, rightly, and two are read as the
#                         compiler's own source: `tools/lc_model_again.py` (inside `blz
#                         check`) walks each, and holds it to its refusal or to its being
#                         accepted (REFUSED).
#   tools/lc_model_unsafe/*, tools/lc_text/*_bad.blz
#                         programs that read freed memory, or that the lifetime checker
#                         can't judge, each refused: `tools/lc_model_gate.py` holds each
#                         to its refusal and to its run.
#   tools/lc_text/copy_ok.blz
#                         a mended program that holds an Arena in a struct, which L020
#                         refuses: the same gate holds it to that (OTHER_RULE).
#   tools/vir_addr_selftest.blz
#                         the fixture of `tools/vir_addr.py`, whose addresses it takes
#                         away one by one: one is of a value that has ended (L015).
#
# Usage:
#   tools/blz_corpus.sh                    every .blz that is ours (NUL-delimited)
#   tools/blz_corpus.sh outside-harness    ...minus src/ std/ test/ rosetta/ (and the
#                                          directories named above), which
#                                          compile under their own harnesses. That
#                                          is a statement about COMPILATION, so only
#                                          a compile gate may use it — a spelling or
#                                          emission gate wants all of them.
#                                          rosetta/ is the strictest of the four:
#                                          tools/rosetta.sh compiles, RUNS and diffs
#                                          every entry, installs a project entry's
#                                          packages first (so its main.blz cannot
#                                          compile in place), and holds
#                                          rejects/*_bad.blz that MUST fail.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
scope="${1:-all}"

case "$scope" in
    all|outside-harness) ;;
    *) echo "blz_corpus.sh: unknown scope '$scope' (want: all | outside-harness)" >&2; exit 2 ;;
esac

cd "$REPO" || exit 2

# Every candidate path, as ./relative/path, NUL-delimited.
candidates() {
    if git rev-parse --is-inside-work-tree > /dev/null 2>&1; then
        # A tracked file deleted in the working tree is still listed; only a
        # file that exists is a program to compile.
        git ls-files -z --cached --others --exclude-standard -- '*.blz' \
            | while IFS= read -r -d '' f; do
                  [ -f "$f" ] && printf './%s\0' "$f"
              done
    else
        find . -name '*.blz' -not -path './build/*' -print0
    fi
}

while IFS= read -r -d '' f; do
    case "$f" in
        ./.git/*|./.blitz/*|./.claude/*|./benchmark/autofix/*) continue ;;
    esac
    # EVIDENCE(ros-loghub): test/apps/ is in the corpus of the shipped-.blz gate
    if [ "$scope" = "outside-harness" ]; then
        case "$f" in
            # test/apps/ holds whole applications no suite test compiles: this gate is
            # their harness.
            ./test/apps/*) ;;
            ./src/*|./std/*|./test/*|./rosetta/*|./benchmark/ai_audit/ref/*|./tools/dangle_scan/*|./tools/lc_model_word/*|./tools/lc_model_door/*) continue ;;
            ./tools/lc_model_unsafe/*|./tools/lc_text/*_bad.blz|./tools/lc_text/copy_ok.blz|./tools/vir_addr_selftest.blz) continue ;;
        esac
    fi
    printf '%s\0' "$f"
done < <(candidates) | sort -uz
