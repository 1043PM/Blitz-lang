#!/usr/bin/env bash
# test/apps/ holds whole multi-file applications — today test/apps/loghub, the
# service written to find what a real program trips over (it found 15 compiler
# defects). No suite test is one of them, so two things hold them here:
#   1. the shipped-.blz gate compiles every one of their files: tools/blz_corpus.sh
#      outside-harness lists every .blz under test/apps/ (test/ is otherwise the
#      suite's own, and excluded there);
#   2. loghub's entry point builds and prints what its fixed input sums to.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$REPO" || exit 1

WANT=$(find test/apps -name '*.blz' -type f | sed 's|^|./|' | sort)
[ -n "$WANT" ] || fail "test/apps/ holds no .blz — the check would be vacuous"
GOT=$(tools/blz_corpus.sh outside-harness | tr '\0' '\n' | grep '^\./test/apps/' | sort)
[ "$WANT" = "$GOT" ] || fail "the shipped-.blz gate does not list every file of test/apps/:
$(diff <(echo "$WANT") <(echo "$GOT") || true)"

APP=test/apps/loghub/src/main.blz
"$BLITZC" "$APP" "$TMP/loghub.c" > "$TMP/fe.log" 2>&1 || { cat "$TMP/fe.log"; fail "the front end rejected $APP"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/loghub.c" -o "$TMP/loghub" -O0 -lm -w || fail "gcc rejected $APP"
OUT=$("$TMP/loghub" 2>&1); RC=$?
EXPECT="metrics=2 events=1 malformed=1 sum=135
mean=67
ok sum=135"
[ "$RC" -eq 0 ] && [ "$OUT" = "$EXPECT" ] || fail "$APP printed (rc=$RC):
$OUT"

echo "PASS api_test_apps.sh ($(wc -l <<< "$WANT") files of test/apps/ in the shipped-.blz gate; loghub runs)"
