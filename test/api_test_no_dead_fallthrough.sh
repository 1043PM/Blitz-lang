#!/usr/bin/env bash
# A block whose last statement always exits emits nothing after it.
#
# Every exiting statement runs what its exit needs on its own branch — a
# `return` its defers, a `break`/`continue` its loop's slice — so the block's
# fall-through end is unreachable. Codegen used to emit the block's defers
# there anyway, as dead C. gcc 16 reads trailing dead statements past a
# `cleanup`-attributed local (the grant scope a file with an `allow` grant opens
# in every function) as control reaching the end of a non-void function, and
# `-Werror=return-type` (BLZ_CWARN) rejected the C: the compiler's own
# emission among it, so `blz rebuild` could not link on gcc 16.
#
# The fixture puts a defer before every shape AST_always_exits names: a
# trailing return, an if/else whose arms both return, a match whose arms all
# return, a loop with no break, `continue`, `break`, `exit(n)`, a generic
# instance and a closure. `finish` declares `-> i64` and ends in `exit(n)`: a
# body that cannot reach its end needs no return (E_MISSING_RETURN reads the
# same AST_always_exits). Two oracles read the emitted C:
#   1. clang -Wunreachable-code, kept to diagnostics the #line map puts in the
#      fixture: no statement of it may be unreachable. This holds on any gcc,
#      so the gate does not depend on the C compiler CI happens to ship.
#   2. gcc -Werror=return-type, the gate that failed — it only bites on a gcc
#      with the false positive, and costs nothing elsewhere.
# The defers are calls to a Blitz function, not `println`: clang does not
# report unreachable code that comes from a macro expansion, and the oracle
# must see the statement. The run then checks every cleanup ran exactly where
# it should — the cut must remove dead code only.
set -euo pipefail
BLITZC="$1"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

command -v clang > /dev/null 2>&1 || fail "clang is not installed — the unreachable-code oracle needs it"

cat > "$TMP/fallthrough.blz" <<'BLZ'
allow unsafe
allow proc exec("/usr/bin/true")

union Shape
    Circle(i64)
    Square(i64)
end

fn note(s: string)
    println(s)
end

fn tail_return(n: i64) -> i64
    defer note("tail_return cleanup")
    if n > 5 return 1 end
    return 0
end

fn both_arms(n: i64) -> i64
    defer note("both_arms cleanup")
    if n > 0
        return 1
    else
        return 2
    end
end

fn every_case(s: Shape) -> i64
    defer note("every_case cleanup")
    match s
        case Shape.Circle(r) => return r
        case Shape.Square(w) => return w * w
    end
end

fn endless(n: i64) -> i64
    defer note("endless cleanup")
    mut i: i64 = 0
    loop
        i = i + 1
        if i > n return i end
    end
end

fn loop_exits()
    for i in 0 .. 4
        if i == 1
            defer note("continue cleanup")
            continue
        end
        if i == 2
            defer note("break cleanup")
            break
        end
        println(i)
    end
end

generic fn pick<T>(a: T, b: T) -> T
    defer note("pick cleanup")
    return b
end

fn apply(x: i64, f: fn(i64) -> i64) -> i64
    return f(x)
end

fn finish(code: i64) -> i64 performs unsafe
    defer note("never printed")
    println("finishing")
    exit(code)
end

fn main() performs unsafe
    println(tail_return(9))
    println(both_arms(1))
    println(every_case(Shape.Square(3)))
    println(endless(2))
    loop_exits()
    println(pick(4, 7))
    println(apply(5, fn(n: i64) -> i64
        defer note("closure cleanup")
        return n + 1
    end))
    println(finish(3))
end
BLZ

(cd "$TMP" && "$BLITZC" fallthrough.blz fallthrough.c) > "$TMP/fe.log" 2>&1 \
    || { cat "$TMP/fe.log"; fail "the front end rejected the fixture"; }

# Non-vacuity: the fixture must open the grant scope the gcc false positive
# needs, or oracle 2 tests nothing.
grep -q '__attribute__((cleanup(__blitz_grants_leave)))' "$TMP/fallthrough.c" \
    || fail "the fixture's functions open no grant scope — oracle 2 would be vacuous"

clang $BLZ_CSEM -I "$REPO/lib" -fsyntax-only -Wunreachable-code "$TMP/fallthrough.c" > "$TMP/clang.log" 2>&1 \
    || { head -20 "$TMP/clang.log"; fail "clang rejected the emitted C"; }
if grep -E '^fallthrough\.blz:[0-9]+:[0-9]+: warning: .*\[-Wunreachable-code\]' "$TMP/clang.log"; then
    fail "the emitted C has unreachable statements on the lines above"
fi

gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/fallthrough.c" -o "$TMP/fallthrough" -O0 -lm -lpthread -Werror=return-type 2> "$TMP/gcc.log" \
    || { grep -m5 'error' "$TMP/gcc.log"; fail "gcc -Werror=return-type rejected the emitted C"; }

rc=0
OUT=$("$TMP/fallthrough") || rc=$?
[ "$rc" -eq 3 ] || fail "the program exited $rc, want 3 (finish's exit(3))"
WANT='tail_return cleanup
1
both_arms cleanup
1
every_case cleanup
9
endless cleanup
3
0
continue cleanup
break cleanup
pick cleanup
7
closure cleanup
6
finishing'
[ "$OUT" = "$WANT" ] || { diff <(echo "$WANT") <(echo "$OUT") || true; fail "the cleanups did not run exactly once each, in order"; }
echo "ok"
