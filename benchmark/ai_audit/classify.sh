#!/usr/bin/env bash
# Round 7 — classify a researcher's prompt attempts.
#
# Usage: ./benchmark/ai_audit/classify.sh <model-slug> [--rebaseline]
#        ./benchmark/ai_audit/classify.sh --refs
#
# For each responses/<slug>/NN_*.blz, runs blitzc + gcc, then compares
# stdout against the prompt's expected output. Writes per-prompt rows to
# responses/<slug>/RESULTS.tsv and prints a summary.
#
# --refs grades ref/NN_*.blz — one answer per prompt that follows the prompt's
# constraints exactly, written in the CURRENT language — by the same rule, writes
# no RESULTS.tsv, and exits 1 unless every prompt has a reference that PASSes.
# A prompt whose own reference cannot pass is a prompt no model can answer, so a
# run against it scores the prompt; `blz check` runs this, so the next spelling
# the language retires cannot silently make a prompt unanswerable.

set -u

SLUG=""
REBASELINE=0
REFS=0
for arg in "$@"; do
    case "$arg" in
        --rebaseline) REBASELINE=1 ;;
        --refs)       REFS=1 ;;
        -*)           echo "Unknown flag '$arg'" >&2; exit 2 ;;
        *)            [ -z "$SLUG" ] && SLUG="$arg" ;;
    esac
done
if [ "$REFS" -eq 1 ] && { [ -n "$SLUG" ] || [ "$REBASELINE" -eq 1 ]; }; then
    echo "--refs grades ref/ and takes no slug and no --rebaseline" >&2
    exit 2
fi
if [ -z "$SLUG" ] && [ "$REFS" -eq 0 ]; then
    echo "Usage: $0 <model-slug> [--rebaseline]" >&2
    echo "       $0 --refs" >&2
    echo "Example: $0 claude-opus-4-7" >&2
    exit 2
fi

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PROMPTS_DIR="$REPO_ROOT/benchmark/ai_audit/prompts"
if [ "$REFS" -eq 1 ]; then
    SLUG="ref"
    RESPONSES_DIR="$REPO_ROOT/benchmark/ai_audit/ref"
else
    RESPONSES_DIR="$REPO_ROOT/benchmark/ai_audit/responses/$SLUG"
fi
BLITZC="$REPO_ROOT/build/blitzc"
[ -f "$BLITZC.exe" ] && BLITZC="$BLITZC.exe"
LIB_DIR="$REPO_ROOT/lib"
. "$REPO_ROOT/tools/cflags.sh"   # BLZ_CSEM: flags every compile of emitted C carries
RESULTS="$RESPONSES_DIR/RESULTS.tsv"
# The compiler finds the prelude and `import "std/..."` through std/ in the
# working directory or $BLITZ_HOME. This script is documented to run from
# benchmark/ai_audit/ as well as from the root, so the root is named here
# rather than assumed — otherwise every file fails E_PRELUDE_MISSING and the
# table reports the invocation directory, not the response.
export BLITZ_HOME="$REPO_ROOT"
# One private directory per run: two runs at once (two checkouts' `blz check`)
# must not overwrite each other's emitted C and binaries.
WORK="$(mktemp -d "${TMPDIR:-/tmp}/ai_audit_${SLUG}.XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

if [ ! -d "$RESPONSES_DIR" ]; then
    echo "No responses dir for slug '$SLUG' at $RESPONSES_DIR" >&2
    exit 2
fi
if [ ! -x "$BLITZC" ]; then
    echo "blitzc not found at $BLITZC. Run ./blitz.sh rebuild first." >&2
    exit 2
fi

# Which STAGE rejected this file, read off the compiler's own structured
# marker rather than guessed from the diagnostic's prose.
#
# The prose version of this function was wrong in both directions and the
# corpus proved it. It defaulted to FAIL_PARSE and then let three
# case-insensitive substrings override, so:
#
#   - `E_UNKNOWN_FN: no function named 'print_int' is in scope` matched none of
#     them and was reported as FAIL_PARSE. It is a SemanticError.
#   - `E_ARROW: ... (`->` is the return-type arrow in ...)` is a
#     Syntax Error, but its HINT contains the word "type", so it was reported as
#     FAIL_TYPECHECK.
#
# The second is the one that matters: the classification depended on the WORDING
# of a diagnostic, so improving a message silently moved the audit's numbers —
# a measurement instrument perturbed by the thing it measures. The stage is
# derivable (the compiler prints `Syntax Error` / `SemanticError` / `V00x:` /
# `L0xx:` / `CodegenError`), so it is read, not inferred.
#
# Scanned in PIPELINE ORDER, earliest stage wins, because a later stage's output
# can accompany an earlier stage's failure. `C001`/`C002` are excluded: they are
# contract-verifier INFO lines printed on success, not failures.
classify_stage() {
    local f="$1"
    grep -qE '^Lex Error'                  "$f" && { echo "FAIL_LEX";       return; }
    grep -qE '^Syntax Error'               "$f" && { echo "FAIL_PARSE";     return; }
    grep -qE '^SemanticError'              "$f" && { echo "FAIL_TYPECHECK"; return; }
    grep -qE '^(V00[0-9]|L0[0-9][0-9]):'   "$f" && { echo "FAIL_VERIFY";    return; }
    grep -qE '^CodegenError'               "$f" && { echo "FAIL_CODEGEN";   return; }
    # No recognized marker. Say so — naming a stage here would be a guess, and
    # a guess is indistinguishable from a reading in the output table.
    echo "FAIL_UNKNOWN"
}

# The first diagnostic CODE in the output, for the `error_code` column that has
# been emitting a literal "-" since this harness was written. The codes are the
# stable identifiers (a message can be reworded; `T049` cannot), which is what
# makes a row comparable across compiler versions at all.
first_code() {
    local c
    c="$(grep -vE '^C00[12]:' "$1" \
        | grep -oE '\b([ETLVRNG][0-9]{3}|E_[A-Z0-9_]+|L00[0-9]-[A-Z])\b' \
        | head -1)"
    # Not every diagnostic carries a code (an older parse message is bare text).
    # "-" is the column's existing empty marker, kept so a frozen snapshot and a
    # fresh one read the same way.
    echo "${c:--}"
}

extract_expected() {
    # Pulls the first fenced code block under "## Expected output" from a prompt file.
    awk '/^## Expected output/{flag=1; next}
         flag && /^```/{c++; if (c==2) exit; next}
         flag && c==1 {print}' "$1"
}

classify_one() {
    local prompt_file="$1"
    local response_file="$2"
    local basename
    basename="$(basename "$prompt_file" .md)"
    local tmp_c="$WORK/${basename}.c"
    local tmp_bin="$WORK/${basename}"
    local tmp_stderr="$WORK/${basename}.err"
    local tmp_stdout="$WORK/${basename}.out"

    if [ ! -f "$response_file" ]; then
        echo -e "$basename\tMISSING\t-\t(no response file)"
        return
    fi

    # Step 1: blitzc (lex/parse/typecheck/verify/codegen → .c)
    # Blitz emits some diagnostics (V00x, semantic errors) to stdout, not
    # stderr — capture both via 2>&1 redirection into the same file.
    if ! "$BLITZC" run "$response_file" "$tmp_c" >"$tmp_stderr" 2>&1; then
        local stderr_content
        stderr_content="$(grep -vE '^C00[12]:' "$tmp_stderr" | head -3 | tr '\n' '|')"
        local cat; cat="$(classify_stage "$tmp_stderr")"
        local code; code="$(first_code "$tmp_stderr")"
        echo -e "$basename\t$cat\t$code\t$stderr_content"
        return
    fi

    # Step 2: gcc on emitted C
    if ! gcc $BLZ_CSEM -I "$LIB_DIR" "$tmp_c" -o "$tmp_bin" -w -lm 2>"$tmp_stderr"; then
        local gcc_excerpt
        gcc_excerpt="$(grep -E "error:" "$tmp_stderr" | head -2 | tr '\n' '|')"
        echo -e "$basename\tFAIL_GCC\t-\t$gcc_excerpt"
        return
    fi

    # Step 3: run + compare stdout
    "$tmp_bin" > "$tmp_stdout" 2>/dev/null
    local expected actual
    expected="$(extract_expected "$prompt_file")"
    actual="$(cat "$tmp_stdout")"

    if [ "$expected" = "$actual" ]; then
        echo -e "$basename\tPASS\t-\t-"
    else
        local diff_excerpt
        diff_excerpt="$(diff <(echo "$expected") <(echo "$actual") | head -4 | tr '\n' '|')"
        echo -e "$basename\tFAIL_RUNTIME\t-\t$diff_excerpt"
    fi
}

# A RESULTS.tsv is a SNAPSHOT of one compiler against one set of saved
# responses — and the responses are frozen by the README's "no fixing before
# save" rule while the compiler is not. So a re-run months later does not
# re-measure the model; it measures how far the LANGUAGE moved underneath it.
#
# That is not hypothetical. The nine committed snapshots are from 2026-05-23,
# and re-running them today changes 130 of 150 rows — dominated by deliberate
# retirements (`print_int`, `->` for field access, `HashMap_string_i64_*`,
# `.items`), so every model now looks worse for writing correct 2026-05 Blitz.
# The Round 7 write-ups (07_ai_hostile_audit__*.md) quote these rows as a
# v1→v2→v3 narrative, so an overwrite silently desynchronizes the numbers from
# the prose that interprets them, with nothing to notice.
#
# Hence: refuse by default. Re-baselining is a legitimate act — it just has to
# be a decision someone took, not a side effect of running the script to look
# at something.
if [ "$REFS" -eq 1 ]; then
    # Grading the references: nothing is recorded, so there is no snapshot to
    # protect, and the verdict is the exit status.
    RESULTS="$WORK/RESULTS.tsv"
elif [ -f "$RESULTS" ] && [ "$REBASELINE" -eq 0 ]; then
    echo "✗ $RESULTS already exists — refusing to overwrite." >&2
    echo "" >&2
    echo "  It is a snapshot of a PAST compiler against frozen responses. Re-running" >&2
    echo "  now re-measures the language's drift, not the model, and the Round 7" >&2
    echo "  write-ups quote its rows." >&2
    echo "" >&2
    echo "  To read it:      cat $RESULTS" >&2
    echo "  To re-baseline:  $0 $SLUG --rebaseline   (then update R07*)" >&2
    exit 3
fi

STAMP="# compiler: $("$BLITZC" --version 2>/dev/null | head -1 | tr -d '\t') | commit: $(git -C "$REPO_ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown) | classified: $(date +%Y-%m-%d)"

{
    echo "$STAMP"
    echo -e "prompt\tclassification\terror_code\tdetail"
    for prompt_file in "$PROMPTS_DIR"/*.md; do
        basename="$(basename "$prompt_file" .md)"
        response_file="$RESPONSES_DIR/$basename.blz"
        classify_one "$prompt_file" "$response_file"
    done
} | tee "$RESULTS"

echo ""
echo "Summary:"
grep -v '^#' "$RESULTS" | tail -n +2 | awk -F'\t' '{c[$2]++} END {for (k in c) print "  " k ": " c[k]}' | sort

if [ "$REFS" -eq 1 ]; then
    total="$(ls "$PROMPTS_DIR"/*.md | wc -l)"
    passed="$(grep -v '^#' "$RESULTS" | tail -n +2 | awk -F'\t' '$2 == "PASS"' | wc -l)"
    echo ""
    # A reference whose prompt was renamed or removed answers nothing, and the
    # loop above (over prompts) would never look at it.
    stray=0
    for ref_file in "$RESPONSES_DIR"/*.blz; do
        [ -e "$ref_file" ] || continue
        if [ ! -f "$PROMPTS_DIR/$(basename "$ref_file" .blz).md" ]; then
            echo "✗ $(basename "$ref_file") answers no prompt in prompts/" >&2
            stray=1
        fi
    done
    [ "$stray" -eq 0 ] || exit 1
    if [ "$passed" -ne "$total" ]; then
        echo "✗ $passed of $total prompts have a reference answer that passes — a prompt without one cannot be answered in the current language" >&2
        exit 1
    fi
    echo "✅ $total of $total prompts answered by their reference in the current language"
    exit 0
fi

echo ""
echo "Full table saved to: $RESULTS"
