#!/usr/bin/env bash
# Result's members written with the type in front (#864): `Result.Ok(v)`,
# `Result.Error(e)`, `case Result.Ok(v)`, `if const Result.Ok(v) = …`, a
# comparison and a bare value. Each is E_MEMBER_SPELLING naming what was written
# and the bare replacement (test/test_member_rejects.blz pins the messages),
# and NO diagnostic of any of them names the C spelling `Result_Ok` /
# `Result_Error`, which the author never wrote. A rejects test can only ask for
# a text that is there; this asks for one that is not, over every message the
# compile prints.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="${1:-$REPO/build/blitzc}"
BLITZC="$(cd "$(dirname "$BLITZC")" && pwd)/$(basename "$BLITZC")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_result_member.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -8 <<< "$2"; FAILS=$((FAILS + 1)); }

HEAD='fn f() -> Result<i64>
    return Ok(5)
end
'
# <name> | the body of main
ROWS='arm_ok|match f();    case Result.Ok(v) => println(v);    case Error(e) => println(e);end
arm_error|match f();    case Ok(v) => println(v);    case Result.Error(e) => println(e);end
if_const|if const Result.Ok(v) = f();    println(v);end
ctor_ok|const r: Result<i64> = Result.Ok(5);println(r ?? 0)
ctor_error|const r: Result<i64> = Result.Error(LookupError.NoMatch, "bad");println(r ?? 0)
compare|const r = f();println(r == Result.Ok(5))
value|const x = Result.Ok;println(1)'

n=0
while IFS='|' read -r key body; do
    n=$((n + 1))
    { printf '%s\nfn main()\n' "$HEAD"; tr ';' '\n' <<< "$body" | sed 's/^/    /'; printf 'end\n'; } > "$TMP/$key.blz"
    (cd "$TMP" && BLITZ_HOME="$REPO" "$BLITZC" run "$key.blz" "$TMP/$key.c" > "$TMP/$key.out" 2>&1); rc=$?
    [ "$rc" != 0 ] || fail "$key: compiled" "$(cat "$TMP/$key.out")"
    grep -q "E_MEMBER_SPELLING: \`[^\`]*Result\.\(Ok\|Error\)" "$TMP/$key.out" \
        || fail "$key: no E_MEMBER_SPELLING naming the spelling written" "$(cat "$TMP/$key.out")"
    ! grep -q "Result_\(Ok\|Error\)" "$TMP/$key.out" \
        || fail "$key: a diagnostic names Result_Ok / Result_Error" "$(grep "Result_\(Ok\|Error\)" "$TMP/$key.out")"
done <<< "$ROWS"

if [ "$FAILS" -ne 0 ]; then echo "$FAILS check(s) failed over $n rows"; exit 1; fi
echo "OK: Result's members written with their type ($n positions) are E_MEMBER_SPELLING, and no message names Result_Ok"
