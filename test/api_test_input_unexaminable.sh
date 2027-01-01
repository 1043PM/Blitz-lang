#!/usr/bin/env bash
# The compiler asks one question of its input path — is it a regular file? —
# and the answer is a Result<bool> (#230). A path that is absent or names
# something else is "not a regular file"; a path that could not be examined is
# reported with the system's reason, in both output modes, not as the former.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$TMP" || fail "cannot cd"

# One component longer than NAME_MAX: stat fails with ENAMETOOLONG for any user.
long="$(printf 'n%.0s' $(seq 300)).blz"

err="$("$BLITZC" "$long" out.c 2>&1 >/dev/null)" && fail "an input that cannot be examined was accepted"
[ "$err" = "cannot read input '$long': cannot stat '$long': File name too long" ] \
    || { echo "$err"; fail "the text mode does not report why the input could not be examined"; }

json="$("$BLITZC" --json "$long" 2>/dev/null)" && fail "--json accepted an input that cannot be examined"
grep -qF "\"message\":\"cannot read input '$long': cannot stat '$long': File name too long\"" <<< "$json" \
    || { echo "$json"; fail "the JSON mode does not report why the input could not be examined"; }

# The other answer is unchanged: an absent path is not a regular file.
err="$("$BLITZC" absent.blz out.c 2>&1 >/dev/null)" && fail "an absent input was accepted"
[ "$err" = "cannot read input 'absent.blz': not a regular file" ] || { echo "$err"; fail "an absent input is not reported as not a regular file"; }
echo "PASS api_test_input_unexaminable.sh"
