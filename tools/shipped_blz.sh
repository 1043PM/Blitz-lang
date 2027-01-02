#!/usr/bin/env bash
#
# EVERY SHIPPED .blz REACHES A LINKED BINARY — the `shipped .blz` phase of
# `blz check`.
#
# INCLUDE BY DEFAULT: the include list is the whole repo (tools/blz_corpus.sh
# outside-harness), and each exclusion below states why, so a .blz in a
# directory nobody has created yet is gated automatically.
#
# Two earlier versions of this gate were the ad-hoc shape Golden Rule #8 bans:
# v1 globbed examples/ only and missed demo.blz (13 dead __print_str__ calls
# after Round 46); v2 added the repo root and still missed
# benchmark/k_nucleotide.blz and benchmark/monte_carlo_parallel.blz, which were
# dead the same way for the same reason. Each version handled the input in
# front of the author and not the next one. An enumerated include list cannot
# stop doing that, so the polarity is inverted instead.
#
# Excluded, each for a reason that is about the FILES, not about whether they
# currently pass:
#   src|std      the compiler's own source — `rebuild` compiles it
#   (lib/ is NOT excluded.) It was, on the stated ground that it "holds
#                fragments that are not standalone programs" — which was
#                false: lib/ has never held a .blz fragment, only whole
#                programs. lib/prelude.blz stopped compiling when `import
#                "stdio.h"` stopped resolving and sat dead for six months
#                behind that sentence, which is the third instance of the
#                failure this gate's own header describes. An exclusion is a
#                claim about the files; this one was checked and removed
#   test         has deliberate *_bad fixtures that MUST fail; the native suite
#                is their harness. test/apps/ is not excluded: a whole
#                application (loghub) no suite test compiles
#   rosetta      tools/rosetta.sh is its harness, and a stricter one: it
#                compiles, RUNS and diffs every entry, installs a project
#                entry's packages before compiling, and holds rejects/*_bad.blz
#                that must fail
#   ai_audit     ref/ is ours, and `classify.sh --refs` compiles, runs and
#                diffs it
#   dangle_scan  tools/dangle_scan/: fixtures that plant a use-after-free the
#                lifetime checker rejects; `tools/dangle_scan.sh --self-test`
#                compiles them ablated and requires each planted pointer kept
#   lc_model_word tools/lc_model_word/: what the word `unkept` answers for; the shipped
#                checker refuses more than half of them, rightly. tools/lc_model_gate.py
#                asks both checkers of each, and builds and runs it
#   lc_model_door tools/lc_model_door/: the programs whose walks are made again from their
#                notes; most are refused, rightly. tools/lc_model_again.py holds each to that
#   autofix      benchmark/autofix/{blz,js,py,rs} — its own header says "5
#                intentional errors marked with ERROR comments". The errors
#                ARE the benchmark, same as ai_audit — but unlike ai_audit it
#                is checked against that claim rather than skipped:
#                test/api_test_autofix_corpus.sh requires it to fail only
#                inside ERROR-marked functions and to build and run once the
#                five are fixed, which is how its undeclared rot showed
#   .blitz|.git  fetched packages and VCS internals, not this repo's source
# Compile + link only; running them is not the point and several sleep or
# render on a timer.
#
# THE COMPILE IS THE CORPUS PASS'S (tools/corpus_emit.sh). Every file this gate
# lists is in the pass — `outside-harness` is `all` less the harnessed
# directories — compiled by this compiler as this gate compiled it, `blitzc
# <file> <out.c>` from the repository root, with trace channels that change
# nothing emitted (corpus_emit.sh checks that on every pass). So the C and the
# exit status are read off the pass `blz check` makes after the rebuild
# (BLITZ_CORPUS_EMIT), or off a pass of its own when run alone, and this gate's
# own work is the link, one file per worker. A listed file no row of the pass
# names fails: nothing compiled it.
#
# The link's flags are the build's: BLZ_CWARN, which `blz check` supplies. The
# runtime's header is read precompiled (tools/pch.sh), made in this run's own
# scratch and under those same warnings: a header that breaks one of them has no
# precompiled form, and every program is compiled with its text and fails.
#
# Usage: tools/shipped_blz.sh [blitzc]   (BLZ_CWARN set, as `blz check` sets it)
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO" || exit 2
. tools/cflags.sh
. tools/pch.sh
export BLZ_PCH_ROAD=shipped
if [ -z "${BLZ_CWARN+x}" ]; then
    echo "shipped_blz.sh: BLZ_CWARN is unset — \`blz check\` supplies it" >&2
    exit 2
fi
BIN="${1:-$REPO/build/blitzc}"

EX_WORK="$(mktemp -d "${TMPDIR:-/tmp}/blitz_shipped.XXXXXX")"
EX_PASS="$(tools/corpus_emit.sh --for "$BIN")" || { rm -rf "$EX_WORK"; exit 1; }
trap 'rm -rf "$EX_WORK"; [ "$EX_PASS" = "${BLITZ_CORPUS_EMIT:-}" ] || rm -rf "$EX_PASS"' EXIT
EX_TRACE="$(tools/corpus_emit.sh --trace-lines)"
export EX_WORK EX_PASS EX_TRACE EX_BIN="$BIN" BLZ_CSEM BLZ_CSIZE BLZ_CWARN

# ship_one <path as the corpus lists it>: <name>.ok, or <name>.fail saying what failed.
ship_one() {
    local ex="$1" key rc name c pch
    # Path, not basename: two files named mandelbrot.blz (a benchmark and a
    # corpus entry) once reported and wrote under one name, so a failure did
    # not say which file failed.
    name="$(echo "${ex#./}" | tr '/' '_')"
    key="$(printf '%s' "$ex" | cksum | tr ' ' '_')"
    rc="$(awk -F'\t' -v k="$key" '$1 == k {print $2; exit}' "$EX_PASS/index.tsv")"
    c="$EX_PASS/u/$key.c"
    pch="$(blz_pch_args gcc lib "$EX_WORK" "$c" $BLZ_CSEM $BLZ_CSIZE -O0 $BLZ_CWARN)"
    if [ -z "$rc" ]; then
        printf '  ✗ %s (not in the corpus pass)\n' "$name" > "$EX_WORK/$name.fail"
    elif [ "$rc" != 0 ]; then
        # The compiler's own report: the .err less every trace channel's lines.
        grep -Ev "$EX_TRACE" "$EX_PASS/u/$key.err" > "$EX_WORK/$name.diag"
        { printf '  ✗ %s (blitz)\n' "$name"; head -n 5 "$EX_WORK/$name.diag" | sed 's/^/      /'; } > "$EX_WORK/$name.fail"
    elif grep -q '^int main(' "$c" && : > "$EX_WORK/peak/$name.ran" \
         && ! blz_peak_run "$EX_WORK/peak/$name.kb" gcc $BLZ_CSEM $BLZ_CSIZE $pch -I lib "$c" -o "$EX_WORK/$name.bin" -O0 -lm $(blz_extern_libs "$c") $BLZ_CWARN > "$EX_WORK/$name.err" 2>&1; then
        # A definitions-only module (no `fn main`, no `test` block) emits no
        # `main` and cannot LINK, so linking is asked of a file only when the
        # emitted C actually has one — read off the artifact, not guessed from
        # the source. Compiling it is still gated, and that half is the half
        # that matters: lib/models.blz sat with a V003 machine that reaches no
        # terminal state, and was excluded from this gate on the false ground
        # that lib/ holds "fragments".
        { printf '  ✗ %s (gcc)\n' "$name"; head -n 5 "$EX_WORK/$name.err" | sed 's/^/      /'; } > "$EX_WORK/$name.fail"
    elif ! BLZ_JUDGE="$EX_BIN" blz_extern_ask "$pch" gcc "$c" $BLZ_CSEM $BLZ_CSIZE -I lib -O0 > "$EX_WORK/$name.err" 2>&1; then
        { printf '  ✗ %s (a binding of a C function)\n' "$name"; head -n 5 "$EX_WORK/$name.err" | sed 's/^/      /'; } > "$EX_WORK/$name.fail"
    else
        : > "$EX_WORK/$name.ok"
    fi
    rm -f "$EX_WORK/$name.bin"
}
export -f ship_one blz_extern_libs

# NUL-delimited: a path with a space must not split into two filenames.
# EVIDENCE(ros-loghub): the shipped-.blz gate compiles what this corpus lists
tools/blz_corpus.sh outside-harness > "$EX_WORK/files"
# The width: the jobs setting lowered to what memory holds (tools/fanout.sh),
# and each link's peak checked against the figure it was divided by.
. "$REPO/tools/fanout.sh"
export -f blz_peak_run
BLZ_PEAK_TOOL="$(blz_peak_tool "$EX_WORK")"; export BLZ_PEAK_TOOL
mkdir -p "$EX_WORK/peak"
ship_jobs="$(blz_fanout_jobs)"
xargs -0 -n 1 -P "$ship_jobs" bash -c 'ship_one "$1"' _ < "$EX_WORK/files"
total=$(tr -cd '\0' < "$EX_WORK/files" | wc -c)
failed=$(find "$EX_WORK" -name '*.fail' | wc -l)
ok=$(find "$EX_WORK" -name '*.ok' | wc -l)
find "$EX_WORK" -name '*.fail' -print0 | sort -z | xargs -0 -r cat
if [ "$total" -eq 0 ]; then
    echo -e "\033[31m✗ tools/blz_corpus.sh listed no shipped .blz — the gate checked nothing\033[0m"
    exit 1
fi
if [ "$failed" -gt 0 ] || [ "$ok" -ne "$total" ]; then
    echo -e "\033[31m✗ $failed of $total shipped .blz failed to compile\033[0m"
    exit 1
fi
if [ "$ship_jobs" -gt 1 ]; then
    blz_peak_gate "shipped .blz links" "$EX_WORK/peak" "$(find "$EX_WORK/peak" -name '*.ran' | wc -l | tr -d ' ')" "$BIN" || exit 1
fi
echo -e "\033[32m✅ $total shipped .blz compiled.\033[0m"
