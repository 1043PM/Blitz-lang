#!/usr/bin/env bash
# Reachable-only emission (src/codegen_reach.blz): a function body reaches the
# emitted C only when a root of the program reaches it.
#
# One fixture per KIND of edge or root, each with a function `reach_<kind>`
# that nothing but that edge names, and a function `never_<kind>` that nothing
# names at all. Every fixture must:
#   - emit `reach_<kind>`'s body — the edge was followed (an edge the pass
#     missed would leave a prototype with no definition: a link error, or a
#     silently missing body under `-c`);
#   - emit NO body for `never_<kind>` — the fixture is not passing because
#     nothing was taken out (the control row);
#   - compile under the gate's own C flags and print what it should.
# The kinds are the lowerings that name a function without the author writing
# the call: a derived helper's call of a stand-in, a closure instance, a spawn
# trampoline, an f-string's Show, a machine event's contract, a function's
# contract, a struct invariant's checker, a Destroy wrapper, a `test` block,
# and the two roots outside `main`: a library unit's `pub` functions and a
# function the C runtime calls (`__attribute__((constructor))`).
#
# A function nothing reaches costs the unit nothing: no prototype either, and a
# std/ function added where no program calls it leaves `println(1)`'s C byte for
# byte as it was (#391).
#
# Last, a body emitted after removed ones keeps the .blz line `#line` gives it.
# EVIDENCE(src-codegen): a body that no root reaches is not in the C
set -euo pipefail
BLITZC="$1"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
CWARN="-Werror=implicit-function-declaration -Werror=return-type"
export BLITZ_HOME="$REPO"   # the fixtures compile from their own directory

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

# (A function that the program defines is `__blitz_own_<name>` in C.)
has_body() { grep -qE "^[^ #/].*[^A-Za-z0-9_](__blitz_own_)?$2\(.*\) \{\$" "$1"; }

# check <kind> <expected stdout> [compiler flags...] — fixture $TMP/<kind>.blz
check() {
    local kind="$1" want="$2"; shift 2
    local c="$TMP/$kind.c"
    (cd "$TMP" && "$BLITZC" "$@" "$kind.blz" "$c") > "$TMP/$kind.fe" 2>&1 \
        || { cat "$TMP/$kind.fe"; fail "$kind: the front end rejected it"; }
    has_body "$c" "reach_$kind" || fail "$kind: reach_$kind has no body — the edge through $kind was not followed"
    if has_body "$c" "never_$kind"; then fail "$kind: never_$kind was emitted — nothing was taken out"; fi
    if grep -q "never_$kind(" "$c"; then fail "$kind: never_$kind's body is gone but its prototype is not"; fi
    gcc $BLZ_CSEM $BLZ_CSIZE -I "$REPO/lib" "$c" -o "$TMP/$kind" -O0 -lm -lpthread $CWARN -w 2> "$TMP/$kind.gcc" \
        || { head -20 "$TMP/$kind.gcc"; fail "$kind: gcc rejected the trimmed C"; }
    local got
    got=$("$TMP/$kind" 2>&1) || fail "$kind: the program failed: $got"
    [ "$got" = "$want" ] || fail "$kind: printed '$got', expected '$want'"
}

cat > "$TMP/derive.blz" <<'BLZ'
struct Inner
    v: i64
end

fn Inner_equal(a: *Inner, b: *Inner) -> bool
    return reach_derive(a.v, b.v)
end

fn reach_derive(x: i64, y: i64) -> bool
    return x == y
end

fn never_derive() -> i64
    return 1
end

@derive(Equal)
struct Outer
    inner: Inner
end

fn main()
    const a = Outer { inner: Inner { v: 1 } }
    const b = Outer { inner: Inner { v: 1 } }
    println(a.equal(&b))
end
BLZ
check derive "true"

cat > "$TMP/closure.blz" <<'BLZ'
fn apply(x: i64, f: fn(i64) -> i64) -> i64
    return f(x)
end

fn reach_closure(n: i64) -> i64
    return n * 3
end

fn never_closure(n: i64) -> i64
    return n
end

fn main()
    println(apply(4, reach_closure))
end
BLZ
check closure "12"

cat > "$TMP/spawn.blz" <<'BLZ'
import "std/concurrency.blz"

fn reach_spawn(ch: Channel<i64>, n: i64) -> Result<void> performs sync
    ch.send(n * 2)?
    return Ok()
end

fn never_spawn(n: i64) -> i64
    return n
end

fn main() performs sync
    mut tasks = Arena.new(16 * 1024)
    defer tasks.destroy()
    mut ch: Channel<i64> = Channel.new(&tasks, 1)
    spawn(&tasks) reach_spawn(ch, 21)
    println(ch.recv(&tasks) ?? -1)
end
BLZ
check spawn "42"

cat > "$TMP/show.blz" <<'BLZ'
struct Temp
    c: i64
end

fn Temp_toString(self: *Temp, arena: *Arena) -> string
    return reach_show(arena, self.c)
end

fn reach_show(arena: *Arena, c: i64) -> string
    return f"{c}C"
end

fn never_show(arena: *Arena) -> string
    return f"{1}"
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    const t = Temp { c: 21 }
    println(f"{t}")
end
BLZ
check show "21C"

cat > "$TMP/event.blz" <<'BLZ'
fn reach_event(n: i64) -> bool
    return n > 0
end

fn never_event(n: i64) -> bool
    return n < 0
end

machine Meter
    state Idle
    state Busy
    state Off terminal
    on start(n: i64): Idle -> Busy
        require reach_event(n)
    end
    on shutdown: Idle | Busy -> Off
end

fn main()
    mut m = Meter { state: Meter.Idle }
    _ = m.start(3)
    println(m.state == Meter.Busy)
end
BLZ
check event "true"

cat > "$TMP/contract.blz" <<'BLZ'
fn reach_contract(n: i64) -> bool
    return n >= 0
end

fn never_contract(n: i64) -> bool
    return n < 0
end

fn halve(n: i64) -> i64
    require reach_contract(n)
    return n / 2
end

fn main()
    println(halve(10))
end
BLZ
check contract "5"

cat > "$TMP/invariant.blz" <<'BLZ'
fn reach_invariant(v: i64) -> bool
    return v >= 0
end

fn never_invariant(v: i64) -> bool
    return v < 0
end

struct Counter
    value: i64
    invariant reach_invariant(value)
end

fn main()
    mut c = Counter { value: 1 }
    c.value = 2
    println(c.value)
end
BLZ
check invariant "2"

cat > "$TMP/destroy.blz" <<'BLZ'
@derive(Destroy)
struct Handle
    name: string
end

fn Handle_destroy(self: *Handle)
    reach_destroy(self.name)
end

fn reach_destroy(name: string)
    println(name)
end

fn never_destroy(name: string)
    print(name)
end

fn main()
    mut arena = Arena.new(4096)
    mut h: *Handle = Handle_allocTracked(&arena)
    h.name = "closed"
    arena.destroy()
end
BLZ
check destroy "closed"

cat > "$TMP/test.blz" <<'BLZ'
fn reach_test(n: i64) -> i64
    return n + 1
end

fn never_test(n: i64) -> i64
    return n
end

test "adds one"
    assertEq(reach_test(1), 2)?
end
BLZ
(cd "$TMP" && "$BLITZC" test.blz test.c) > "$TMP/test.fe" 2>&1 || { cat "$TMP/test.fe"; fail "test: the front end rejected it"; }
has_body "$TMP/test.c" reach_test || fail "test: reach_test has no body — the edge from a test block was not followed"
if has_body "$TMP/test.c" never_test; then fail "test: never_test was emitted"; fi
gcc $BLZ_CSEM $BLZ_CSIZE -I "$REPO/lib" "$TMP/test.c" -o "$TMP/test" -O0 -lm -lpthread -w || fail "test: gcc rejected the trimmed C"
"$TMP/test" > "$TMP/test.out" 2>&1 || { cat "$TMP/test.out"; fail "test: the harness failed"; }

# A unit with no `main` is a library: its `pub` functions are the roots.
cat > "$TMP/library.blz" <<'BLZ'
fn reach_library(n: i64) -> i64
    return n * 2
end

fn never_library(n: i64) -> i64
    return n
end

pub fn api_entry(n: i64) -> i64
    return reach_library(n)
end
BLZ
(cd "$TMP" && "$BLITZC" library.blz library.c) > "$TMP/library.fe" 2>&1 || { cat "$TMP/library.fe"; fail "library: the front end rejected it"; }
has_body "$TMP/library.c" api_entry || fail "library: the pub function api_entry has no body"
has_body "$TMP/library.c" reach_library || fail "library: reach_library has no body"
if has_body "$TMP/library.c" never_library; then fail "library: never_library was emitted"; fi
cat > "$TMP/client.c" <<'C'
#include <stdint.h>
#include <stdio.h>
int64_t api_entry(int64_t n);
int main(void) { printf("%lld\n", (long long)api_entry(21)); return 0; }
C
gcc $BLZ_CSEM -I "$REPO/lib" -c "$TMP/library.c" -o "$TMP/library.o" -O0 -w || fail "library: gcc rejected the trimmed C"
gcc $BLZ_CSEM "$TMP/client.c" "$TMP/library.o" -o "$TMP/client" -lm -lpthread || fail "library: the client does not link against the pub function"
[ "$("$TMP/client")" = "42" ] || fail "library: the client printed $("$TMP/client")"

# A function the C runtime calls: the startup constructor a non-default task
# stack writes is named by nothing in the unit.
cat > "$TMP/ctor.blz" <<'BLZ'
fn reach_ctor() -> i64
    return 7
end

fn never_ctor() -> i64
    return 0
end

fn main()
    println(reach_ctor())
end
BLZ
check ctor "7" --task-stack-kb=512
grep -q '__attribute__((constructor))' "$TMP/ctor.c" || fail "ctor: the fixture no longer writes a constructor"
has_body "$TMP/ctor.c" __blitz_configure_concurrency || fail "ctor: the constructor's body was taken out"

# The cut keeps every kept line's .blz position: the header of a body emitted
# after removed ones is still attributed to its own declaration's line, as C
# counts it from the directives the trimmed unit carries.
cat > "$TMP/lines.blz" <<'BLZ'
fn never_lines(n: i64) -> i64
    return n + 1
end

fn reach_lines(n: i64) -> i64
    return n - 1
end

fn main()
    println(reach_lines(1))
end
BLZ
check lines "0"
at=$(awk -v name=__blitz_own_reach_lines '
    /^#line [0-9]+ "/ { n = $2; f = $3; gsub(/"/, "", f); next }
    { if ($0 ~ ("[^A-Za-z0-9_]" name "\\(.*\\) \\{$")) { print f ":" n; exit } ; if (f != "") n++ }' "$TMP/lines.c")
[ "$at" = "lines.blz:5" ] || fail "lines: reach_lines' header is attributed to '$at', not lines.blz:5"

# An unreachable function added to std/ costs a program that does not call it
# zero bytes: the same program, compiled against a copy of std/ with one more
# Blitz-bodied function after std/io.blz's first declaration (so every std line
# after it moves), emits the same C once the two homes' paths are taken out.
# (Both read all of std/, as the compiler does beside a copy that it wasn't built beside: BLITZ_STD_DECLS=all. What a
# compile that reads a part leaves out is test/api_test_std_decls.sh's.)
export BLITZ_STD_DECLS=all
mkdir -p "$TMP/home" "$TMP/p1"
cp -r "$REPO/std" "$REPO/lib" "$TMP/home/"
awk '{ print } !done && /^end$/ { print "\npub fn File_probeUnreached(n: i64) -> i64\n    return n * 3 + 1\nend"; done = 1 }' \
    "$REPO/std/io.blz" > "$TMP/home/std/io.blz"
grep -q File_probeUnreached "$TMP/home/std/io.blz" || fail "zero-cost: the probe function was not inserted into the std/ copy"
printf 'fn main()\n    println(1)\nend\n' > "$TMP/p1/main.blz"
(cd "$TMP/p1" && BLITZ_HOME="$REPO" "$BLITZC" main.blz base.c && BLITZ_HOME="$TMP/home" "$BLITZC" main.blz probe.c) > "$TMP/p1.fe" 2>&1 \
    || { cat "$TMP/p1.fe"; fail "zero-cost: the front end rejected println(1)"; }
grep -q File_probeUnreached "$TMP/p1/probe.c" && fail "zero-cost: the unreachable std function reached println(1)'s C"
sed "s|$REPO/||g" "$TMP/p1/base.c" > "$TMP/p1/base.n"
sed "s|$TMP/home/||g" "$TMP/p1/probe.c" > "$TMP/p1/probe.n"
diff -u "$TMP/p1/base.n" "$TMP/p1/probe.n" > "$TMP/p1/diff" \
    || { head -20 "$TMP/p1/diff"; fail "zero-cost: an unreachable std function changed println(1)'s C"; }

# The same holds for the other file-scope declarations a std/ addition writes
# (#421): a `pub struct`, a top-level `const`, and a generic instance (`Vec<f64>`)
# only an unreachable function instantiates — its struct, and the stop chain's
# frame-table lines for its methods.
mkdir -p "$TMP/home2"
cp -r "$REPO/std" "$REPO/lib" "$TMP/home2/"
awk '{ print } !done && /^end$/ { print "\npub struct EmissionProbeBox\n    a: i64\n    b: i64\nend\n\npub const EMISSION_PROBE_LIMIT: i64 = 4242"; done = 1 }' \
    "$REPO/std/io.blz" > "$TMP/home2/std/io.blz"
awk '{ print } !done && /^end$/ { print "\npub fn String_emissionGeneric(arena: *Arena) -> i64\n    mut v: Vec<f64> = Vec.new(arena, 4)\n    v.push(1.5)\n    return v.length\nend"; done = 1 }' \
    "$REPO/std/string.blz" > "$TMP/home2/std/string.blz"
grep -q EmissionProbeBox "$TMP/home2/std/io.blz" && grep -q String_emissionGeneric "$TMP/home2/std/string.blz" \
    || fail "zero-cost types: the probes were not inserted into the std/ copy"
(cd "$TMP/p1" && BLITZ_HOME="$TMP/home2" "$BLITZC" main.blz probe2.c) > "$TMP/p2.fe" 2>&1 \
    || { cat "$TMP/p2.fe"; fail "zero-cost types: the front end rejected println(1) against the probed std/"; }
for name in EmissionProbeBox EMISSION_PROBE_LIMIT Vec_f64; do
    grep -q "$name" "$TMP/p1/probe2.c" && fail "zero-cost types: $name reached println(1)'s C"
done
sed "s|$TMP/home2/||g" "$TMP/p1/probe2.c" > "$TMP/p1/probe2.n"
diff -u "$TMP/p1/base.n" "$TMP/p1/probe2.n" > "$TMP/p1/diff2" \
    || { head -20 "$TMP/p1/diff2"; fail "zero-cost types: an unused std type, constant or instance changed println(1)'s C"; }

# And what a kept body names stays: a struct, a typedef'd enum, a constant and
# a generic instance used by main — each as only a type, a value or a
# member — are emitted and the program builds; a struct only an unreached
# function names is not (the control row).
cat > "$TMP/types.blz" <<'BLZ'
const SCALE: i64 = 3

enum Mode
    Fast
    Slow
end

struct KeptBox
    n: i64
end

struct DroppedBox
    n: i64
end

fn never_types() -> i64
    const d = DroppedBox { n: 1 }
    return d.n
end

fn reach_types(b: KeptBox) -> i64
    return b.n * SCALE
end

fn main()
    mut v: Vec<f64> = Vec.new(ambient, 2)
    v.push(2.5)
    const m: Mode = Mode.Slow
    println(reach_types(KeptBox { n: 4 }))
    println(m == Mode.Slow)
    println(v.length)
end
BLZ
check types "$(printf '12\ntrue\n1')"
grep -q 'struct KeptBox' "$TMP/types.c" || fail "types: KeptBox, which main uses, was taken out"
grep -q 'DroppedBox' "$TMP/types.c" && fail "types: DroppedBox, which only an unreached function names, reached the C"

echo "PASS: reachable-only emission follows every edge kind, drops what nothing reaches, and the trimmed C builds and runs"
