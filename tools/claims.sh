#!/usr/bin/env bash
# The claim tool (tools/claims/, #2152) built by this tree's compiler and run.
#
#   tools/claims.sh check | why <id> [--changed] | of <file>:<line> | bare <path> | accept <id> [--cases "<why>"] | sync <document>
#   tools/claims.sh --self-test      the tool's own tests
#
# `check` compares with origin/master, or with $BLITZ_CERT_BASE where the gate
# names another tree. The tool is built again only when a source is newer.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
export BLITZ_HOME="$ROOT"
# A path of its own: build/programs/claims is any claims.blz that was compiled.
BIN="$ROOT/build/claims_tool/claims"

if [ "${1:-}" = --self-test ]; then
    cd "$ROOT"
    . "$ROOT/tools/fanout.sh"
    width=$(blz_fanout_jobs 300)
    logs=$(mktemp -d "${TMPDIR:-/tmp}/blitz_claims.XXXXXX")
    trap 'rm -rf "$logs"' EXIT
    n=0
    for t in tools/claims/*_test.blz; do
        n=$((n + 1))
        while [ "$(jobs -rp | wc -l)" -ge "$width" ]; do wait -n || true; done
        { ./blitz.sh test "$t" > "$logs/$n" 2>&1 && : > "$logs/$n.ok"; } &
    done
    wait
    failed=0
    for ((i = 1; i <= n; i++)); do
        [ -e "$logs/$i.ok" ] || { cat "$logs/$i"; failed=1; }
    done
    [ "$n" -gt 0 ] || { echo "claims: the self-test found no test" >&2; exit 1; }
    [ "$failed" -eq 0 ] && echo "claims: the self-test passed ($n files of tests)"
    exit "$failed"
fi

stale=false
[ -x "$BIN" ] || stale=true
for src in "$ROOT"/tools/claims/*.blz "$ROOT/build/blitzc"; do
    [ "$src" -nt "$BIN" ] && stale=true
done
if $stale; then
    built=$("$ROOT/blitz.sh" "$ROOT/tools/claims/claims.blz" 2>&1) || { printf '%s\n' "$built" >&2; exit 2; }
    mkdir -p "${BIN%/*}"
    cp "$ROOT/build/programs/claims" "$BIN.$$"
    mv "$BIN.$$" "$BIN"
fi

if { [ "${1:-}" = check ] || [ "${3:-}" = --changed ]; } && [ -n "${BLITZ_CERT_BASE:-}" ]; then
    set -- "$@" --base "$BLITZ_CERT_BASE"
fi
"$BIN" "$@" --as tools/claims.sh
