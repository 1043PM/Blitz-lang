#!/usr/bin/env bash
# A function-like declaration whose C return type is `Result_void` ends its
# fall-through exit with `return Ok_void();`, however the type was spelled — an
# omitted return type or an explicit `-> Result<void>` — and whichever emitter
# lowers it: a plain function, a generic instance, a closure's helper, a
# closure-taking function's per-call-site instance (plain and generic), a
# closure made per instantiation of the template it is written in, and a spawn
# literal's task body. They used to keep one copy each of that rule, and only
# the plain function's read the emitted type: the others tested whether the
# return type was OMITTED, so `-> Result<void>` fell off the end of a non-void C
# function and its caller's `?` read an indeterminate Result ("Fatal error
# propagating to main: (null)").
#
# Needs the api_test shape: the evidence is the emitted C itself, compiled with
# `-Werror=return-type` (the suite compiles with `-w`, which hides exactly this
# class), and then the program's run reading each Result through `?`.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$REPO" || fail "cannot cd to the repo"

SRC="$TMP/fallthrough.blz"
cat > "$SRC" <<'EOF'
// Plain functions — the control row.
fn plain_explicit(x: i64) -> Result<void>
    require x > 0
end

fn plain_omitted(x: i64)
    println(x)
end

// Generic instances.
generic fn gen_explicit<T>(x: T) -> Result<void>
    require x > 0
end

generic fn gen_omitted<T>(x: T)
    require x > 0
end

// Closure-taking functions, lowered to one instance per call site.
fn hof_explicit(x: i64, body: fn(i64) -> i64) -> Result<void>
    println(body(x))
end

fn hof_omitted(x: i64, body: fn(i64) -> i64)
    println(body(x))
end

generic fn ghof_explicit<T>(x: T, body: fn(T) -> T) -> Result<void>
    require body(x) > 0
end

// A closure-taking function that reads its closure's Result through `?`.
fn run(x: i64, body: fn(i64) -> Result<void>) -> Result<void>
    body(x)?
    return Ok()
end

// A closure written in a template: made once per instantiation.
generic fn in_template<T>(x: T) -> Result<void>
    run(1, fn(n: i64) -> Result<void>
        if x < 0 println(n) end
    end)?
end

fn launch(arena: *Arena, k: i64) performs sync
    spawn(arena) fn()
        if k < 0 println("never") end
    end
end

fn main() performs sync
    plain_explicit(1)?
    plain_omitted(2)?
    gen_explicit<i64>(3)?
    gen_omitted<i64>(4)?
    hof_explicit(5, fn(n: i64) -> i64
        return n
    end)?
    hof_omitted(6, fn(n: i64) -> i64
        return n
    end)?
    ghof_explicit<i64>(7, fn(n: i64) -> i64
        return n
    end)?
    run(7, fn(n: i64) -> Result<void>
        println(n + 1)
    end)?
    in_template<i64>(9)?
    mut arena = Arena.new(4096)
    defer arena.destroy()
    launch(&arena, 10)
    println("done")
end
EOF

"$BLITZC" run "$SRC" "$TMP/fallthrough.c" > "$TMP/blitzc.log" 2>&1 \
    || { cat "$TMP/blitzc.log"; fail "the fixture does not compile"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/fallthrough.c" -o "$TMP/fallthrough" -lm \
    -Werror=return-type 2> "$TMP/gcc.log" || {
    grep -m 12 -E "return-type|error" "$TMP/gcc.log"
    fail "a Result_void function-like body falls off its end without returning"
}
# EVIDENCE(errors-void-emitted): the emitted C returns Ok_void() at the end
out="$("$TMP/fallthrough" 2>&1)" || { echo "$out"; fail "a fall-through Result<void> was read as an Error"; }
want=$'2\n5\n6\n8\ndone'
[ "$out" = "$want" ] || { echo "got:"; echo "$out"; fail "the fixture printed something else"; }
echo "PASS: every Result_void emitter ends its fall-through with Ok_void()"
