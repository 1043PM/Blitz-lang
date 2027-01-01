#!/usr/bin/env bash
# E_TARG_CTX names the two sources a generic call's type arguments can come from —
# an argument that carries them and the slot its value flows into — and says what
# each lacked at THIS call, because the fix follows from which one it was. It
# used to name only the annotation, so a call whose fix was a typed argument read
# as needing a binding; and it advised an annotation for a template no annotation
# can inform (`assertOk` returns Result<void>, so a declared type describes the
# RESULT), sending the author to write a binding that fails the same way.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="${1:-$REPO/build/blitzc}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

cat > "$TMP/targ_ctx.blz" <<'BLZ'
generic fn none<T>(n: i64) -> Result<T>
    return Error(LookupError.NoMatch, "none")
end

test "each position"
    none(1)?
    const q = none(2)
    assertOk(none(3))?
    const x: i64 = none(4)
end
BLZ

OUT=$(cd "$REPO" && "$BLITZC" "$TMP/targ_ctx.blz" "$TMP/out.c" 2>&1)
line() { grep "targ_ctx.blz:$1: E_TARG_CTX: \`$2\`" <<< "$OUT"; }

# No slot, and the template returns its own parameter: an annotation would work.
L7=$(line 7 none) || fail "no E_TARG_CTX for the unannotated binding: [$OUT]"
grep -q "there is none with a declared type" <<< "$L7" || fail "an unannotated binding has no slot: [$L7]"
grep -q "Bind it with an annotation (\`mut x: <Type> = none(...)\`)" <<< "$L7" || fail "an annotation would supply it, so say so: [$L7]"

# A statement: no slot either, and binding it with an annotation is a fix.
L6=$(line 6 none) || fail "no E_TARG_CTX for the statement call: [$OUT]"
grep -q "there is none with a declared type" <<< "$L6" || fail "a statement flows into no slot: [$L6]"

# A template no annotation can inform: advising one is advice that cannot work.
L8A=$(line 8 assertOk) || fail "no E_TARG_CTX for assertOk: [$OUT]"
grep -q "none could supply them" <<< "$L8A" || fail "assertOk must say no declared type could supply it: [$L8A]"
grep -q "Bind it with an annotation" <<< "$L8A" && fail "assertOk must not suggest an annotation: [$L8A]"
grep -q "Give the call its type argument explicitly: \`assertOk<T>(...)\`" <<< "$L8A" || fail "assertOk's fix is the type argument: [$L8A]"

# A slot that exists but is not the type the template returns: named, with its type.
L9=$(line 9 none) || fail "no E_TARG_CTX for the mismatched slot: [$OUT]"
grep -q "cannot supply them" <<< "$L9" || fail "a slot that cannot supply the arguments must say so: [$L9]"

# Every diagnostic names the argument source too, which is the other fix.
[ "$(grep -c 'An argument: none carries it' <<< "$OUT")" -eq 5 ] || fail "each diagnostic must name the argument source: [$OUT]"
exit 0
