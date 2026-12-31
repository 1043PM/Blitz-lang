#!/usr/bin/env bash
# `--trace=contracts` must not change what a program does: each contract
# predicate is evaluated exactly once, traced or not. The trace event reports
# the verdict the check itself tests, instead of evaluating the predicate again.
#
# The oracle is observable: every predicate calls a function that prints a line
# to stdout. The program's stdout must be identical with and without the flag,
# and the traced run's events must still be there. Predicates cover each
# emission path: a non-integer predicate (require, ensure, invariant, a machine
# event, a generic instance) and an integer comparison with a call in an
# operand (the 128-bit path).
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_trace_once.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

cat > once.blz <<'EOF'
fn tick(tag: i64, ok: bool) -> bool
    print("eval ")
    println(tag)
    return ok
end

fn weight(tag: i64, n: i64) -> i64
    print("eval ")
    println(tag)
    return n
end

struct Box
    v: i64
    invariant tick(5, v >= 0)
end

machine Door
    state Shut
    state Open
    state Off terminal
    on open(k: i64): Shut -> Open
        require tick(6, k > 0)
        ensure tick(7, k > 0)
    end
    on shutdown: Shut | Open -> Off
end

fn plain(n: i64) -> i64
    require tick(1, n > 0)
    require weight(2, n) >= 1
    ensure tick(3, result > 0)
    ensure weight(4, result) > 0
    return n
end

generic fn ident<T>(x: T) -> T
    require tick(8, true)
    return x
end

fn main()
    println(plain(3))
    mut b: Box = Box { v: 1 }
    b.v = 2
    mut d: Door = Door { state: Door.Shut }
    d.open(4)?
    println(ident<i64>(9))
end
EOF

"$BLITZC" run once.blz once_plain.c >/dev/null 2>err.txt || fail "blitzc rejected the program" "$(cat err.txt)"
"$BLITZC" run once.blz once_traced.c --trace=contracts >/dev/null 2>err.txt || fail "blitzc rejected the traced program" "$(cat err.txt)"
for v in plain traced; do
    gcc $BLZ_CSEM -I "$REPO/lib" "once_$v.c" -o "once_$v.bin" -O0 -lm -lpthread -w 2>&1 || fail "gcc rejected the $v program"
    "./once_$v.bin" > "out_$v.txt" 2> "err_$v.txt" || fail "the $v program exited non-zero" "$(cat err_$v.txt)"
done
[ -s out_plain.txt ] || fail "the program printed nothing — the oracle would be vacuous"
grep -q '^eval 8$' out_plain.txt || fail "the generic clause never ran — the oracle would be vacuous"
cmp -s out_plain.txt out_traced.txt || fail "--trace=contracts changed the program's output (a predicate ran again)" \
    "$(diff out_plain.txt out_traced.txt)"
grep -q '"passed":true' err_traced.txt || fail "the traced run reported no contract event"
echo "ok: every traced predicate is evaluated once ($(grep -c eval out_plain.txt) evaluations, same as untraced)"
