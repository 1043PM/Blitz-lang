#!/usr/bin/env bash
# A stop's report reaches the test harness whole, whatever its length: a
# `stops "<text>"` whose text lies past byte 1024 of the report passes, and a
# FAILED line carries the report's tail (the call and its line). The report goes
# through a pipe the harness reads to its end, so a report larger than the
# pipe's own buffer (64 KB) must neither be cut nor deadlock the child's write.
# Each case has a control: a text that is NOT in the report still fails.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$REPO" || fail "cannot cd to the repo"

# 120 conjuncts of a short name ~ 3 KB of predicate; 900 of a name of 100
# letters ~ 105 KB, past the pipe buffer. The length is the name's, since an
# expression nests 1000 levels at the most (E_NEST_DEPTH).
LONG="n$(printf 'x%.0s' {1..99})"
for CASE in "120 n" "900 $LONG"; do
    read -r N V <<< "$CASE"
    PRED=""
    for ((i = 0; i < N; i++)); do PRED+="$V != $((1000000 + i)) and "; done
    cat > "$TMP/long$N.blz" <<EOT
fn f($V: i64) -> i64
    require ${PRED}$V < 0
    return $V
end

test "tail of the report is matched" stops "$V < 0"
    println(f(5))
end

test "absent text still fails" stops "no such text"
    println(f(5))
end

test "last call site survives" stops "f(5) at"
    println(f(5))
end
EOT
    "$BLITZC" "$TMP/long$N.blz" "$TMP/long$N.c" > "$TMP/fe.log" 2>&1 || { cat "$TMP/fe.log"; fail "front end rejected N=$N"; }
    gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/long$N.c" -o "$TMP/long$N" -O0 -lm -w || fail "gcc rejected N=$N"
    OUT=$(timeout 60 "$TMP/long$N" 2>&1); RC=$?
    # The longest case has to be longer than the pipe's buffer, or it asks nothing.
    [ "$N" -ne 900 ] || [ "${#PRED}" -gt 100000 ] || fail "N=$N: a predicate of ${#PRED} bytes"
    [ "$RC" -eq 1 ] || fail "N=$N: exit $RC, expected 1 (one control test fails)"
    grep -qxF "test tail of the report is matched ... ok" <<< "$OUT" || fail "N=$N: tail text not matched"
    grep -qxF "test last call site survives ... ok" <<< "$OUT" || fail "N=$N: call site cut"
    grep -q 'test absent text still fails ... FAILED: stopped with ".*f(5) at .*", which does not contain "no such text"' <<< "$OUT" \
        || fail "N=$N: FAILED line lost the report's tail"
done
echo "PASS api_test_stop_report_length.sh"
