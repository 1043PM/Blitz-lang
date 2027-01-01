#!/usr/bin/env bash
# `blz halts` says that it can't tell, and exits 1. Its row stands apart, since the
# sentences that rest on api_test_blz_links.sh rest on every line of that file.
set -uo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
RC=0; OUT="$("$REPO/bin/blz" halts any.blz)" || RC=$?
if [ "$RC" -ne 1 ] || [ "$OUT" != "I can't tell, and no program can for all of them." ]; then
    echo "FAIL: blz halts claims to know (exit $RC): $OUT"; exit 1
fi
echo "OK: blz halts claims nothing"
