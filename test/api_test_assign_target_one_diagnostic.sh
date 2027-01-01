#!/usr/bin/env bash
# An assignment whose target already has a diagnostic gets no second one about
# the target's kind (#1044).
#
# `zz.x = 5` is E_UNDECLARED: `zz` is nothing, so "writes a field of `zz`, a
# temporary value" (E_ASSIGN_TEMP) on top of it describes a thing that does not
# exist. Both diagnostics sit on the same line, and a `rejects` block holds
# lines (EXPECT-ONLY), not how many diagnostics a line has — so the count is
# taken here.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="$1"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_assign_one.XXXXXX")
trap 'rm -rf "$DIR"' EXIT
fail=0

# expect <name> <statement> <code of the only diagnostic>
expect() {
    local name="$1" stmt="$2" want="$3" rc=0 out codes
    cat > "$DIR/$name.blz" <<SRC
struct S
    x: i64
end

fn two() -> i64
    return 2
end

fn mk() -> S
    return S { x: 1 }
end

fn main()
    $stmt
    println(two() + mk().x)
end
SRC
    out=$("$BLITZC" run "$DIR/$name.blz" "$DIR/out.c" 2>&1) || rc=$?
    codes=$(grep -oE "$name\.blz:[0-9]+: [A-Z]+_?[A-Z0-9_]*" <<< "$out" | sort | tr '\n' ' ' || true)
    if [ "$rc" -eq 0 ] || [ "$codes" != "$name.blz:14: $want " ]; then
        echo "FAIL: \`$stmt\`: expected only $want at line 14, got: ${codes:-none} (rc=$rc)"
        echo "$out"
        fail=1
    fi
}

# The target is already reported: that diagnostic, and no other.
expect undeclared_owner      'zz.x = 5'      E_UNDECLARED
expect undeclared_owner_deep 'zz.a.b = 5'    E_UNDECLARED
expect undeclared_call_owner 'zz().x = 5'    E_UNKNOWN_FN
expect function_owner        'two.x = 5'     E_FN_VALUE
expect undeclared_name       'zz = 5'        E_UNDECLARED
# The control: a target nothing else reports is the one E_ASSIGN_TEMP.
expect temporary_owner       'mk().x = 5'    E_ASSIGN_TEMP
expect function_name         'two = 5'       E_ASSIGN_TEMP

[ "$fail" -eq 0 ] || exit 1
echo "an assignment target that is already reported gets one diagnostic"
