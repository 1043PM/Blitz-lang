#!/usr/bin/env bash
#
# WHICH MARKDOWN IS OURS, and which of it TEACHES — one definition, read by
# every gate over the docs.
#
# WHY THIS FILE EXISTS. The same reason as tools/blz_corpus.sh, one file type
# over. Two gates read the docs and each picked its own scope by hand:
# doc_snippets.sh walks `find docs -name '*.md'` (148 files) while
# lint_doc_canon.sh listed `docs/ai/*.md docs/ai/skills/*.md` (23). So the gate
# that COMPILES a snippet and the gate that checks its CALL SPELLING disagreed
# about what the docs are, and 198 retired call sites sat in the 125-file
# difference — invisible, in exactly the corpus an agent learns Blitz from.
# That is the hole cf3c77f closed for `.blz` reopening for `.md`.
#
# TWO QUESTIONS, NOT ONE, and keeping them apart is the point:
#
#   all       every Markdown file this repo owns. Nothing is outside a gate's
#             VIEW — the gate decides what to do about a hit, not whether to
#             look.
#
#   advisory  a regex matching the files whose content is a RECORD rather than
#             instruction: an archived document (the research rounds, vision docs and
#             the project's history are in the research repository). Editing one to satisfy a gate destroys the
#             evidence it exists to hold — the same reasoning that exempts an
#             `<!-- archival-banner -->` doc from the stale-reference lint and
#             keeps recorded model output out of blz_corpus.sh.
#
#             ADVISORY IS NOT EXEMPT. A gate reports these; it just does not
#             FAIL on them. "Outside the file list" and "reported and not
#             failed" look the same on a green run and are not the same thing:
#             one is a decision a reader can see and revisit, the other is
#             silence.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO" || exit 2

# EVIDENCE(contrib-check): the snippets compiled are those of CLAUDE.md, README.md and docs/
# EVIDENCE(readme-check-covers): README and docs are the enforced corpus, and archived ones are not
case "${1:-all}" in
    all)
        { [ -f CLAUDE.md ] && echo CLAUDE.md
          [ -f README.md ] && echo README.md
          # What an agent is told is a doc too: the path-scoped rules and the skills. Named,
          # not all of .claude/, which holds other checkouts (.claude/worktrees).
          find docs .claude/rules .claude/skills -name '*.md' -type f 2>/dev/null | sort; }
        ;;
    advisory)
        printf '%s' '/archive/'
        ;;
    *)
        echo "doc_corpus.sh: unknown scope '${1}' (want: all | advisory)" >&2; exit 2 ;;
esac
