#!/usr/bin/env bash
# A dot-form generic call with no binding is reported ONCE, at the call.
#
# Two ways it used to be reported twice: (1) in a generic body, by the template
# walk and again by each instance walk, in different words (the template's `T`,
# then the instance's `i64`), so the instance's report was not recognised as the
# template's; (2) inside an operator, as E_TYPE_UNRESOLVED for the operand the
# rejected call left untyped, before the E_TARG_CTX that is its cause. The
# EXPECT-DIAGNOSTIC tests cannot see either: they assert a text is present, not
# that it is alone.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="$1"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

# reject <file>: compile it, which must fail, and set N to the number of
# diagnostics the front end printed.
reject() {
    local rc=0
    "$BLITZC" "$1" "$TMP/out.c" > "$TMP/log" 2>&1 || rc=$?
    [ "$rc" -ne 0 ] || fail "$(basename "$1") compiled; it must be rejected"
    N=$(grep -cE '^(Semantic|Codegen)Error' "$TMP/log" || true)
}

cat > "$TMP/inst.blz" <<'BLZ'
generic struct Box<T>
    v: T
end

generic fn Box_pair<T, U>(b: *Box<T>, u: U) -> T
    return b.v
end

generic fn outer<T>(b: *Box<T>) -> T
    return b.pair(2.5)
end

fn main()
    mut b: Box<i64> = Box<i64> { v: 3 }
    mut c: Box<f64> = Box<f64> { v: 1.5 }
    println(outer<i64>(&b))
    println(outer<f64>(&c))
end
BLZ
reject "$TMP/inst.blz"
[ "$N" = "1" ] || { cat "$TMP/log"; fail "a call in a generic body with two instantiations was reported $N times, want 1"; }
grep -q 'E_TARG_CTX' "$TMP/log" || { cat "$TMP/log"; fail "the one report is not E_TARG_CTX"; }

for spelling in 'n.pick(2.5)' 'pick(n, 2.5)'; do
    cat > "$TMP/op.blz" <<BLZ
generic fn pick<T, U>(a: T, b: U) -> T
    return a
end

fn f(n: i64) -> i64
    require $spelling > 0
    return n
end

fn main()
    println(f(3))
end
BLZ
    reject "$TMP/op.blz"
    [ "$N" = "1" ] || { cat "$TMP/log"; fail "\`$spelling > 0\` was reported $N times, want 1 (the call's E_TARG_CTX)"; }
    grep -q 'E_TARG_CTX' "$TMP/log" || { cat "$TMP/log"; fail "the one report for \`$spelling > 0\` is not E_TARG_CTX"; }
done
exit 0
