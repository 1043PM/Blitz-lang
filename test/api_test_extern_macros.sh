#!/usr/bin/env bash
# A C header that an `@extern` binds changes no text but the call of a binding
# (#2065): each program is run by the edit build and with --release.
#   1. macros of a type, a keyword, a function, a constant, a parameter and a
#      printing function of the runtime, in a body that calls the binding and in
#      one that doesn't: `#define i64 short` made far(70000) print 4465;
#   2. the same against the wrappers: a command and a `symbol:`, whose own Blitz
#      name the header defines too;
#   3. what a macro of the runtime's writes when it is expanded further down;
#   4. the binding's own C name stays the header's macro: one that must stand at
#      the call (`alloca`) and one that is another name;
#   5. a header with state, and a second header that needs the first's macro;
#   6. a macro binding that uses a name which is another's at the call, the
#      program's, a type of Blitz's or a macro of the runtime's, is E_EXTERN_MACRO
#      and never another value; with `symbol:` it is right, and a macro that says
#      where it stands (`__LINE__`) is no such one; one that counts its expansions
#      (`__COUNTER__`) can't be told from one, and the message says so;
#   7. a signature that isn't the header's is still refused;
#   8. a pragma of the header's ends with it too: options that take `x != x` for
#      false, a struct's layout, clang's floating point.
set -euo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/blitz_extern_macros.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"
fail() { echo "FAIL: $1"; if [ $# -gt 1 ]; then echo "$2"; fi; exit 1; }

# is <name> <what it prints, lines joined by a space>: by both builds.
is() {
    local how out
    for how in "" --release; do
        out=$("$REPO/blitz.sh" run "$1.blz" $how 2>&1) || fail "$1 $how did not build or run" "$out"
        out=$(grep -v '^blitz:' <<< "$out" | tr '\n' ' ')
        [ "$out" = "$2 " ] || fail "$1 $how prints '$out', and '$2' is right"
    done
}
# refused <name> <text>
refused() {
    local how out
    for how in "" --release; do
        if out=$("$REPO/blitz.sh" run "$1.blz" $how 2>&1); then fail "$1 $how was built" "$out"; fi
        grep -q "$2" <<< "$out" || fail "$1 $how was refused without saying $2" "$out"
    done
}

# 1
cat > reach.h <<'C'
static inline int add(int a, int b) { return a + b; }
#define i64 short
#define far(n) ((n) + 100)
#define LIMIT 5
#define n 7
#define println_i64(x) 0
#define static
#define inline
#define return
#define while if
C
cat > reach.blz <<'B'
@extern(header: "reach.h")
fn add(a: i32, b: i32) -> i32 performs unsafe
end
const LIMIT: i64 = 12
fn far(n: i64) -> i64
    return n + LIMIT
end
fn caller(n: i64) -> i64 performs unsafe
    mut t: i64 = n
    loop
        if t >= 70003 break end
        t = t + 1
    end
    return far(t) + add(1, 2)
end
fn main() performs unsafe
    println(far(70000))
    println(caller(70000))
    println(f"{far(1)} {LIMIT}")
end
B
is reach "70012 70018 13 12"

# 2
cat > wrap.h <<'C'
static int kept;
static inline void put(int v) { kept = v; }
static inline int got(void) { return kept; }
static inline int c_sum(int a, int b) { return a + b; }
#define i32 short
#define i64 char
#define sum(a, b) 1
#define a 9
#define return
C
cat > wrap.blz <<'B'
@extern(header: "wrap.h")
fn put(v: i32) performs unsafe
end
@extern(header: "wrap.h")
fn got() -> i32 performs unsafe
end
@extern(header: "wrap.h", symbol: "c_sum")
fn sum(a: i32, b: i32) -> i32 performs unsafe
end
fn main() performs unsafe
    put(70000)
    println(got())
    println(sum(70000, 2))
end
B
is wrap "70000 70002"

# 3: `append` grows by a macro of the runtime's that casts to `u8*`, and no text of
# this program's says `code` or `site`. `println` writes `long` in the second macro on.
cat > inner.h <<'C'
static inline int one(void) { return 1; }
#define u8 double
#define size_t char
#define uintptr_t char
#define long int
#define code (
#define site (
#define msg (
C
cat > inner.blz <<'B'
@extern(header: "inner.h")
fn one() -> i32 performs unsafe
end
fn main() performs unsafe
    mut sb: StringBuilder = StringBuilder.new(ambient, 1)
    for i in 0 .. 100
        sb.append("0123456789")
    end
    mut v: Vec<i64> = Vec.new(ambient, 1)
    for i in 0 .. 300
        v.push(i)
    end
    println(sb.build().length + v[299] + one())
end
B
is inner "1300"

# 4
cat > place.h <<'C'
#include <alloca.h>
#include <stdint.h>
#include <string.h>
#define grab(size) ((int64_t)(intptr_t)alloca(size))
static inline void fill(int64_t p, int64_t size, int v) { memset((void*)(intptr_t)p, v, (size_t)size); }
static inline int64_t total(int64_t p, int64_t size) {
    int64_t all = 0;
    for (int64_t k = 0; k < size; k++) all += ((unsigned char*)(intptr_t)p)[k];
    return all;
}
static inline int twice_v2(int a) { return a * 2; }
#define twice twice_v2
C
cat > place.blz <<'B'
@extern(header: "place.h")
fn grab(size: i64) -> i64 performs unsafe
end
@extern(header: "place.h")
fn fill(p: i64, size: i64, v: i32) performs unsafe
end
@extern(header: "place.h")
fn total(p: i64, size: i64) -> i64 performs unsafe
end
@extern(header: "place.h")
fn twice(a: i32) -> i32 performs unsafe
end
fn main() performs unsafe
    const p: i64 = grab(4096)
    const q: i64 = grab(4096)
    fill(p, 4096, 1)
    fill(q, 4096, 2)
    println(total(p, 4096))
    println(total(q, 4096))
    println(twice(21))
end
B
is place "4096 8192 42"

# 5
cat > first.h <<'C'
#define BASE 10
static __thread int calls;
typedef struct { int v; } first_t;
static inline int first(int a) { calls++; return a + BASE + calls; }
C
cat > second.h <<'C'
static inline int second(int a) { first_t t = { first(a) }; return t.v + BASE; }
C
cat > pair.blz <<'B'
@extern(header: "first.h")
fn first(a: i32) -> i32 performs unsafe
end
@extern(header: "second.h")
fn second(a: i32) -> i32 performs unsafe
end
const BASE: i64 = 3
fn again() -> i32 performs unsafe
    return first(1)
end
fn main() performs unsafe
    println(first(1))
    println(again())
    println(second(1))
    println(BASE)
end
B
is pair "12 13 24 3"

# 6
cat > needs.h <<'C'
static inline int c_open(int a, int flags) { return a * flags; }
#define FLAGS 3
#define opens(a) c_open(a, FLAGS)
C
cat > needs.blz <<'B'
@extern(header: "needs.h")
fn opens(a: i32) -> i32 performs unsafe
end
const FLAGS: i64 = 7
fn main() performs unsafe
    println(opens(2))
    println(FLAGS)
end
B
refused needs "E_EXTERN_MACRO.*: opens"
sed 's/header: "needs.h"/header: "needs.h", symbol: "opens"/; s/fn opens/fn c_opens/; s/println(opens/println(c_opens/' needs.blz > named.blz
is named "6 7"
cat > cast.h <<'C'
#define i64 char
#undef String_lit
#define String_lit(x) 5
#define low(a) ((i64)(a))
#define five(a) String_lit(a)
C
cat > cast.blz <<'B'
@extern(header: "cast.h")
fn low(a: i64) -> i64 performs unsafe
end
@extern(header: "cast.h")
fn five(a: i64) -> i64 performs unsafe
end
fn main() performs unsafe
    mut v: Vec<i64> = Vec.new(ambient, 1)
    v.push(300)
    println(low(v[0]))
    println(five(v[0]))
end
B
refused cast "E_EXTERN_MACRO.*: low five"
sed 's/header: "cast.h"/&, symbol: "SYM"/; s/fn low/fn c_low/; s/fn five/fn c_five/; s/println(low/println(c_low/; s/println(five/println(c_five/' cast.blz |
    awk '/SYM/ { held = $0; next } held { s = ($0 ~ /c_low/ ? "low" : "five"); sub(/SYM/, s, held); print held; held = "" } { print }' > cast_named.blz
is cast_named "44 5"
cat > stands.h <<'C'
static inline int at_line(int a, const char* file, int line) { return a + (file[0] != 0) + (line > 0); }
#define at(a) at_line(a, __FILE__, __LINE__)
C
cat > stands.blz <<'B'
@extern(header: "stands.h")
fn at(a: i32) -> i32 performs unsafe
end
fn main() performs unsafe
    println(at(5))
end
B
is stands "7"
printf '#define tally(a) ((a) + 0 * __COUNTER__)\n' > counts.h
sed 's/stands.h/counts.h/; s/at(/tally(/' stands.blz > counts.blz
refused counts "E_EXTERN_MACRO.*__COUNTER__.*: tally"
sed 's/"counts.h"/"counts.h", symbol: "tally"/; s/fn tally(/fn c_tally(/; s/println(tally(/println(c_tally(/' counts.blz > counts_named.blz
is counts_named "5"

# 7
printf 'static inline int first(int* a) { return *a; }\n' > sign.h
cat > sign.blz <<'B'
@extern(header: "sign.h")
fn first(a: i32) -> i32 performs unsafe
end
fn main() performs unsafe
    println(first(1))
end
B
refused sign "pointer"

# 8
cat > pragmas.h <<'C'
#pragma GCC optimize("Ofast")
#pragma pack(1)
#pragma STDC FP_CONTRACT ON
#pragma float_control(precise, off)
static inline double zero(void) { return 0.0; }
C
cat > pragmas.blz <<'B'
@extern(header: "pragmas.h")
fn zero() -> f64 performs unsafe
end
fn is_nan(x: f64) -> bool
    return x != x
end
fn main() performs unsafe
    const z: f64 = zero()
    println(is_nan(z / z))
    println(is_nan(z))
end
B
is pragmas "true false"

# 9. A program that is cut into units reads the headers in one of them, and they can't tell.
cat > either.h <<'C'
#include <stdint.h>
#define extern static
#define where_am() ((int64_t)__LINE__)
#ifdef BLITZ_UNIT_PROGRAM
#define mode() 1
#else
#define mode() 0
#endif
static int64_t inc(int64_t n) { return n + 1; }
C
cat > either.blz <<'B'
@extern(header: "either.h")
fn mode() -> i64 performs unsafe
end
@extern(header: "either.h", symbol: "where_am")
fn there() -> i64 performs unsafe
end
@extern(header: "either.h", symbol: "inc")
fn more(n: i64) -> i64 performs unsafe
end
fn inc(n: i64) -> i64
    return n * 10
end
fn main() performs stdio, unsafe
    println(mode())
    println(there())
    println(more(5) + inc(5))
end
B
is either "0 5 56"
for u in 0 1; do
    out=$(BLITZ_UNITS=$u BLITZ_UNITS_LOG="$PWD/log" BLITZ_UNIT_CACHE="$PWD/cache" BLITZ_HOME="$REPO" "$REPO/blitz.sh" run either.blz 2>&1 | tr '\n' ' ')
    [ "$out" = "0 5 56 " ] || { echo "✗ either.blz with BLITZ_UNITS=$u prints $out"; exit 1; }
done
{ [ ! -s log ] || grep -q "^3 units" log || grep -q "^one unit: .*no units" log; } || { echo "✗ either.blz was not built from units: $(cat log)"; exit 1; }
echo "OK: a header's macros and pragmas reach the call of a binding and nothing else"
