#!/usr/bin/env bash
#
# THE CORPUS, COMPILED ONCE — read by every gate that judges what the compiler
# does with the repo's own Blitz.
#
# WHY. Six gates of `blz check` ask a question of every compilation of every
# .blz that is ours (tools/blz_corpus.sh all, ~1300 files): is every type write
# canonical (tools/canon_probe.sh), does any binding let C choose its type
# (tools/lint_auto_type.sh), does any formatting call take author text as its
# format (tools/lint_format_literal.sh), does a clean compilation enter an error
# path (tools/lint_error_path.sh), is every emitted call an effect edge
# (tools/lint_effect_edges.sh), does every emitted name resolve to a registry
# (tools/symbol_probe.sh). Each used to compile the whole corpus itself: six
# compilations of every file, 13.5 of the gate's 39 minutes on CI's 2-core
# runner. Each reads only its own trace channel or the emitted C, and every
# channel is off by default and prints to stderr, so ONE compilation with every
# channel on answers all six.
#
# WHAT. `tools/corpus_emit.sh <dir> [blitzc]` writes into <dir>:
#   index.tsv    one row per input: <key> TAB <exit status> TAB <path as the corpus lists it>
#   u/<key>.c    the emitted C (empty or absent when the compilation failed)
#   u/<key>.err  everything the compiler wrote to stderr — its diagnostics and
#                every channel's trace lines (`--trace-lines` below separates them)
#   compiler     the compiler's cksum, so a reader never takes a pass another
#                binary made for this one's
# Every input is a plain compile (`blitzc <file> <out.c>`, not `run`): a
# definitions-only module emits too, so nothing that reaches GCC goes unread.
# The compiler runs from the repository root with the input's path as the
# corpus lists it — as a gate's compilation always has, and as the suite runs:
# a compilation's verdict can depend on its working directory (#555).
#
# A seventh reader is the shipped-.blz gate (tools/shipped_blz.sh), which used
# to compile its files a second time for the same verdict: it reads each one's
# exit status and C here and only links.
#
# An eighth is the address check (tools/vir_addr.py): with BLITZ_VIR=addr each compile
# prints the addresses its lowered form states (src/vir_addr.blz), to hold its C to.
#
# A ninth is the check of the kept types (tools/types_again.sh): with BLITZ_TYPES_AGAIN each
# type that a node keeps is worked out again and compared (src/types_again.blz).
#
# The readers: a gate takes the pass named by BLITZ_CORPUS_EMIT when that pass
# was made by the compiler it judges (`blz check` makes one, right after the
# rebuild); run on its own, it makes its own with `tools/corpus_emit.sh --for`.
#
# SOUNDNESS. A channel must change nothing the compiler emits — each says so of
# itself (src/canon_probe.blz, src/codegen_symprobe.blz, src/error_path.blz,
# TC_trace_effect_edges in src/tc_emitted.blz) — or one gate's channel would
# alter what another gate judges. That is checked every pass, not trusted:
# src/main.blz, the largest program, is compiled again with every channel off,
# and its C must be byte-identical to the traced compilation's.
#
# Usage:
#   tools/corpus_emit.sh <dir> [blitzc]        # make the pass
#   tools/corpus_emit.sh --for [blitzc]        # print a pass made by [blitzc]: BLITZ_CORPUS_EMIT's
#                                              #   when it is one, else a new one in a temp dir
#                                              #   the caller removes
#   tools/corpus_emit.sh --trace-lines         # the ERE every trace channel's line matches;
#                                              #   an .err line it does not match is a report
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO" || exit 2

# A line every channel writes is one of these shapes; any other line is the
# compiler's own report (a diagnostic, a warning, `reports: rejects unit`).
TRACE_LINES='^(CANONPROBE|SYMPROBE|SYMPROBE_SUMMARY|SYMPROBE_ERROR)	|^error-path: |^(UNIT|ROW) [^ ]+$|^EDGE [^ ]+ [^ ]+$|^EFFECTS [^ ]+ |^VIR( |	)|^VIRDETECT	|^VIRCHECK	|^VIRADDR	|^TYPESAGAIN	'

if [ "${1:-}" = "--trace-lines" ]; then
    printf '%s\n' "$TRACE_LINES"
    exit 0
fi

compiler_of() {      # compiler_of <blitzc> → the absolute path, or fail
    local b="${1:-build/blitzc}"
    [ -f "$b.exe" ] && [ ! -f "$b" ] && b="$b.exe"
    [ -x "$b" ] || { echo "✗ corpus_emit: no compiler at $b" >&2; return 2; }
    printf '%s/%s\n' "$(cd "$(dirname "$b")" && pwd)" "$(basename "$b")"
}

if [ "${1:-}" = "--for" ]; then
    BIN="$(compiler_of "${2:-}")" || exit 2
    sum="$(cksum < "$BIN")"
    if [ -n "${BLITZ_CORPUS_EMIT:-}" ] && [ -f "$BLITZ_CORPUS_EMIT/index.tsv" ] \
       && [ "$(cat "$BLITZ_CORPUS_EMIT/compiler" 2>/dev/null)" = "$sum" ]; then
        printf '%s\n' "$BLITZ_CORPUS_EMIT"
        exit 0
    fi
    dir="$(mktemp -d "${TMPDIR:-/tmp}/blitz_corpus_emit.XXXXXX")"
    # Ours until the path is handed over — an interrupted pass leaves nothing;
    # the caller removes it after (its own EXIT trap names it).
    trap 'rm -rf "$dir"' EXIT
    "$0" "$dir" "$BIN" >&2 || exit 1
    trap - EXIT
    printf '%s\n' "$dir"
    exit 0
fi

OUT="${1:?usage: corpus_emit.sh <dir> [blitzc] | --for [blitzc] | --trace-lines}"
BIN="$(compiler_of "${2:-}")" || exit 2
rm -rf "$OUT"
mkdir -p "$OUT/u"
OUT="$(cd "$OUT" && pwd)"

tools/blz_corpus.sh all > "$OUT/files"
[ -s "$OUT/files" ] || { echo "✗ corpus_emit: tools/blz_corpus.sh listed nothing" >&2; exit 1; }

# One worker per input, each writing only its own files: parallel writers to
# one file interleave mid-line. The key is a hash, not the path with its
# slashes replaced, which would give a/b_c and a_b/c the same name. Each
# compile's peak RSS is recorded beside its row (u/<key>.kb).
#
# The files of src/ but src/main.blz are compiled without the lifetime model (BLITZ_ABLATE,
# src/lc_told.blz): src/main.blz is every one of them together, and is judged. One by one
# they took as long as the whole compiler, some 170 times. What this pass is read for —
# the C and the channels' lines — the model has no part in. (`quiet`, or each would have a
# line on stderr that no channel wrote, and tools/lint_error_path.sh judges only the files that
# have none.)
. "$REPO/tools/fanout.sh"
no_model() { case "${1#./}" in src/main.blz) ;; src/*) echo --c-only ;; esac; }
one() {
    local f="$1" key rc=0
    key="$(printf '%s' "$f" | cksum | tr ' ' '_')"
    BLITZ_HOME="$REPO" BLITZ_ABLATE="" BLITZ_CANON_PROBE=1 BLITZ_SYMBOL_PROBE=1 \
        BLITZ_TRACE_ERROR_PATH=1 BLITZ_TRACE_EFFECT_EDGES=1 BLITZ_VIR=addr BLITZ_TYPES_AGAIN=1 \
        blz_peak_run "$OUT/u/$key.kb" timeout 300 "$REPO/tools/blzc.sh" $(no_model "$f") "$BIN" "$f" "$OUT/u/$key.c" > /dev/null 2> "$OUT/u/$key.err" || rc=$?
    printf '%s\t%s\t%s\n' "$key" "$rc" "$f" > "$OUT/u/$key.row"
}
export -f one no_model blz_peak_run; export BIN OUT REPO
BLZ_PEAK_TOOL="$(blz_peak_tool "$OUT")"; export BLZ_PEAK_TOOL

# The width (#708): the memory this pass may take, divided by what one worker
# holds — tools/fanout.sh. A worker is one compile. The largest of the corpus is
# src/main.blz, the whole compiler, 1,411 MB: it runs first, alone, and divides
# nothing. The rest is divided by a figure of its own, since the next largest
# held 1,105 MB (src/graph_uses_test.blz, 2027-01-01; 885 on 2026-12-25, before the
# kinds of an Error and the reading of std/ in part, 1,001 on 2026-12-29 and 1,099
# before the advised forms: each time the compiler's own source), and all but the compiler's own
# modules and one test under 105.
# That figure is checked below, not trusted: an input that holds more fails the
# pass. The compiler's modules, each compiled with most of the compiler, go
# first, so the largest inputs meet at the start of every run and never at the
# end of one: what the pass holds at most is seen each time.
REST_MB=1200
main_src="$(tr '\0' '\n' < "$OUT/files" | awk '$0 == "src/main.blz" || $0 == "./src/main.blz" {print; exit}')"
if [ -z "$main_src" ]; then
    echo "✗ corpus_emit: src/main.blz is not in the corpus (tools/blz_corpus.sh all)" >&2
    exit 1
fi
one "$main_src"
main_key="$(printf '%s' "$main_src" | cksum | tr ' ' '_')"
jobs="$(blz_fanout_jobs "$REST_MB" "corpus compile")"
tr '\0' '\n' < "$OUT/files" | awk -v m="$main_src" '
        $0 == m { next } /^(\.\/)?src\// { print; next } { rest[++n] = $0 }
        END { for (i = 1; i <= n; i++) print rest[i] }' | tr '\n' '\0' \
    | xargs -0 -r -P "$jobs" -n 1 bash -c 'one "$1"' _
find "$OUT/u" -name '*.row' -exec cat {} + | sort -k3 > "$OUT/index.tsv"
find "$OUT/u" -name '*.row' -delete

# The figure the width was divided by holds for every input it was divided for:
# one that held more is named. It is a compile that grew — a quadratic, a
# runaway — or the compiler's own growth, and then the figure is what moves.
# Nor may one hold more than src/main.blz, whatever the figure: the compiler
# compiling itself is what every other fan-out is sized by (blz_worker_peak_mb).
main_kb="$(cat "$OUT/u/$main_key.kb" 2>/dev/null || true)"
lim_mb=$REST_MB
[[ "$main_kb" =~ ^[0-9]+$ ]] && [ $(( (main_kb + 1023) / 1024 )) -lt "$lim_mb" ] && lim_mb=$(( (main_kb + 1023) / 1024 ))
over="$(awk -F'\t' -v d="$OUT/u" -v lim="$lim_mb" -v m="$main_key" '
    $1 != m { f = d "/" $1 ".kb"; kb = 0; if ((getline kb < f) > 0 && kb + 0 > lim * 1024) printf "    %s: %d MB\n", $3, (kb + 1023) / 1024; close(f) }' "$OUT/index.tsv")"
if [ -n "$over" ]; then
    if [ "$lim_mb" -lt "$REST_MB" ]; then
        echo "✗ corpus_emit: a compile held more memory than src/main.blz's ($lim_mb MB), the figure every fan-out sized by the self-build is divided by (tools/fanout.sh):" >&2
        printf '%s\n' "$over" >&2
        exit 1
    fi
    echo "✗ corpus_emit: a compile held more than $REST_MB MB, the figure this pass's width is divided by:" >&2
    printf '%s\n' "$over" >&2
    echo "  Find what grew. Where it is the compiler itself, raise REST_MB (tools/corpus_emit.sh) past it: that" >&2
    echo "  lowers how many compiles run at once ($jobs now), and this pass takes longer." >&2
    exit 1
fi

n_in="$(tr -cd '\0' < "$OUT/files" | wc -c)"
n_out="$(wc -l < "$OUT/index.tsv")"
if [ "$n_in" -ne "$n_out" ]; then
    echo "✗ corpus_emit: $n_in inputs listed, $n_out compiled — a worker died without a record" >&2
    exit 1
fi

# The channels change nothing emitted: src/main.blz, compiled with every one off,
# for its C (the compile above is the one that is judged).
if [ ! -s "$OUT/u/$main_key.c" ]; then
    echo "✗ corpus_emit: src/main.blz did not compile under the trace channels" >&2
    exit 1
fi
if ! BLITZ_HOME="$REPO" "$REPO/tools/blzc.sh" --c-only "$BIN" "$main_src" "$OUT/plain_main.c" > /dev/null 2>&1 \
   || ! cmp -s "$OUT/plain_main.c" "$OUT/u/$main_key.c"; then
    echo "✗ corpus_emit: src/main.blz emits different C with the trace channels on than off — a channel changed what it measures, and every gate reading this pass would judge C no build makes" >&2
    exit 1
fi
rm -f "$OUT/plain_main.c"

cksum < "$BIN" > "$OUT/compiler"
echo "corpus compiled once for its nine gates, the files of src/ but main.blz without the lifetime model (src/main.blz holds them all): $n_out inputs, $(awk -F'\t' '$2 == 0' "$OUT/index.tsv" | wc -l) compiled; src/main.blz emits the same C with every trace channel off"
