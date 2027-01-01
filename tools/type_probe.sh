#!/usr/bin/env bash
#
# The type probe over the repo's own Blitz: every question codegen asks "what
# type is this expression?", and whether the typechecker's record (the
# ASTNode.value_ty codegen reads) answered it.
#
# WHY. Codegen does not derive types; it reads the record. A question about an
# unrecorded node is either one the checker legitimately leaves untyped (a
# namespace like `String`, a function name in callee position) or a gap in the
# record — and a gap is where codegen falls back to "unknown" and a consumer has
# to report it. Counting both is what lets a new gap be told from the baseline.
# The instrument was first built to measure codegen's own derivations against
# the record before they were retired (R72).
#
# The compiler side is src/codegen_typeprobe.blz: with BLITZ_TYPE_PROBE set it
# writes one TYPEPROBE line per question to stderr and changes nothing it emits.
#
# USAGE
#   tools/type_probe.sh [binary]                 # summary: site x verdict, raw and distinct
#   tools/type_probe.sh [binary] --show S:V[:N]  # distinct rows of site S, verdict V, NodeType N
#   tools/type_probe.sh [binary] --raw FILE      # also keep the raw TSV in FILE
#
# Verdicts: recorded, unrecorded.

set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO" || exit 2

BIN="build/blitzc"
SHOW=""
RAW=""
while [ $# -gt 0 ]; do
    case "$1" in
        --show) SHOW="${2:-}"; shift 2 ;;
        --raw)  RAW="${2:-}"; shift 2 ;;
        -*)     echo "type_probe.sh: unknown flag '$1'" >&2; exit 2 ;;
        *)      BIN="$1"; shift ;;
    esac
done
BIN="$(realpath "$BIN")" || exit 2
[ -x "$BIN" ] || { echo "type_probe.sh: '$BIN' is not an executable compiler" >&2; exit 2; }

TMPD="$(mktemp -d)"
trap 'rm -rf "$TMPD"' EXIT
export BIN TMPD

# One output file per input: parallel writers to one file interleave mid-line.
. "$REPO/tools/fanout.sh"   # the width: jobs lowered to what memory holds
bash tools/blz_corpus.sh all | xargs -0 -P "$(blz_fanout_jobs)" -I{} bash -c '
    f="{}"
    BLITZ_TYPE_PROBE=1 timeout 120 "$REPO/tools/blzc.sh" "$BIN" run "$f" /dev/null 2>&1 >/dev/null \
      | grep "^TYPEPROBE" | sed "s#^#${f}\t#" > "$TMPD/p$(printf %s "$f" | tr / _).tsv"
'
find "$TMPD" -name 'p*.tsv' -exec cat {} + > "$TMPD/all.tsv"
[ -n "$RAW" ] && cp "$TMPD/all.tsv" "$RAW"

if [ -s "$TMPD/all.tsv" ] || [ -n "$SHOW" ]; then :; else
    echo "type_probe.sh: no TYPEPROBE lines — is '$BIN' built with src/codegen_typeprobe.blz?" >&2
    exit 1
fi

if [ -n "$SHOW" ]; then
    awk -F'\t' -v want="$SHOW" '
        BEGIN { n = split(want, w, ":") }
        $2 != "TYPEPROBE" { next }
        $3 != w[1] || $5 != w[2] { next }
        n > 2 && $4 != w[3] { next }
        { k = $4 "\t" $6 "\t" $7 "\t" $8 "\t" $9; if (!(k in seen)) { seen[k] = 1; print k } }
    ' "$TMPD/all.tsv"
    exit 0
fi

# raw = every question asked; distinct = one per (site, NodeType, verdict,
# derived, recorded, location, lexeme) — the same question from a file the
# corpus compiles twice (an import) counts once.
awk -F'\t' '
    $2 != "TYPEPROBE" { next }
    { key = $3 "\t" $5; raw[key]++
      d = $3 "\t" $4 "\t" $5 "\t" $6 "\t" $7 "\t" $8 "\t" $9
      if (!(d in seen)) { seen[d] = 1; dist[key]++ } }
    END {
        printf "%-14s %-14s %8s %9s\n", "site", "verdict", "raw", "distinct"
        for (k in raw) { split(k, p, "\t"); printf "%-14s %-14s %8d %9d\n", p[1], p[2], raw[k], dist[k] }
    }
' "$TMPD/all.tsv" | { read -r h; echo "$h"; sort; }
