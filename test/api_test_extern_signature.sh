#!/usr/bin/env bash
# A number crosses to a C function as it is, or the binding is refused (#2310): C converts between
# any two number types in silence, and `abs` declared `fn(n: f64) -> i64` gave 7 for -7.9.
#   1. each conversion that can change a value, of an argument and of an answer, is
#      E_EXTERN_SIGNATURE at the declaration's line, with both types named: by `blz run`, by
#      `--release`, by `--json` and by each C compiler that is here;
#   2. what C has under a typedef, wider than declared, or as an enum, a bool or a byte is taken;
#   3. beside a right number, a pointer, a struct and a text ask nothing;
#   4. a name of its own, and the C function's own name, a command too;
#   5. a macro has no prototype: it is as it was;
#   6. a program built from units is asked too, and is built from them; so is one that `graph patch` makes;
#   7. with the question, the C compiler refuses what it refused without: a wrong pointer, by each
#      compiler and from units. A header's warnings are not shown, and refuse nothing;
#   8. a binding that the program never calls is not asked, as its C is not compiled.
set -euo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:-$REPO/build/blitzc}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
WORK=$(mktemp -d "${TMPDIR:-/tmp}/blitz_extern_signature.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"
fail() { echo "FAIL: $1"; if [ $# -gt 1 ]; then echo "$2"; fi; exit 1; }

cat > own.h <<'C'
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
typedef enum { Low, High } level;
typedef enum { Under = -1, Even } side;
typedef unsigned short port;
static inline int c_int(int n) { return n; }
static inline unsigned c_uint(unsigned n) { return n; }
static inline long c_long(long n) { return n; }
static inline long long c_llong(long long n) { return n; }
static inline size_t c_size(size_t n) { return n; }
static inline ssize_t c_ssize(ssize_t n) { return n; }
static inline off_t c_off(off_t n) { return n; }
static inline float c_float(float n) { return n; }
static inline double c_double(double n) { return n; }
static inline char c_char(char n) { return n; }
static inline signed char c_schar(signed char n) { return n; }
static inline unsigned char c_byte(unsigned char n) { return n; }
static inline port c_port(port n) { return n; }
static inline _Bool c_bool(_Bool n) { return n; }
static inline level c_level(level n) { return n; }
static inline side c_side(side n) { return n; }
static inline int c_level_int(int n) { return n; }
static inline int c_is(int n) { return n * 4; }
static inline void c_put(int n) { (void)n; }
static inline int c_sum(int n, ...) { return n; }
#define C_MACRO(n) ((int)(n))
#define c_macro(n) ((int)(n))
C

printf '%s\n' 'static inline int c_mixed(const char* s, int n, Pair p, string t, Pair* q) { return s[0] + n + p.a + (int)BLZ_LEN(t) + q->a; }' > mixed.h

# program <symbol> <params> <return> <args>: main.blz, whose declaration is on line 2
program() {
    printf '@extern(header: "own.h", symbol: "%s")\nfn bound(%s)%s performs unsafe\nend\nenum Rank\n    Low\n    High\nend\nstruct Pair\n    a: i32\n    b: i32\nend\nfn main() performs unsafe\n    %s\nend\n' \
        "$1" "$2" "${3:+ -> $3}" "$4" > main.blz
}
run() { "$REPO/blitz.sh" run main.blz "$@" 2>&1; }

# 1. <C function> <declared parameter> <declared answer> <who is named> <the C type's word>
# EVIDENCE(cwrap-number-refused): each is refused at the line of the declaration, line 2
rows=0
while read -r symbol takes answers named ctype; do
    arg=1; case "$takes" in f*) arg=1.5 ;; esac
    program "$symbol" "n: $takes" "$answers" "println(bound($arg))"
    out=$(run) && fail "$symbol($takes) -> $answers was built" "$out"
    line=$(grep -E "^main\.blz:2:.*error: .*E_EXTERN_SIGNATURE__bound__$named" <<< "$out") && [[ "$line" == *"$ctype"* ]] \
        || fail "$symbol($takes) -> $answers: $named and $ctype not named at line 2" "$out"
    rows=$((rows + 1))
done <<'T'
c_int f64 i32 n__f64 int
c_int f32 i32 n__f32 int
c_int i64 i32 n__i64 int
c_int u32 i32 n__u32 int
c_int i32 u32 returns__u32 int
c_int i32 i16 returns__i16 int
c_int i32 f32 returns__f32 int
c_int i32 u64 returns__u64 int
c_int i32 char returns__char int
c_uint i32 u32 n__i32 unsigned
c_uint u32 i32 returns__i32 unsigned
c_long f64 i64 n__f64 long
c_long i64 i32 returns__i32 long
c_long i64 f64 returns__f64 long
c_llong u64 i64 n__u64 long
c_llong i64 u64 returns__u64 long
c_size i64 u64 n__i64 size_t
c_size u64 i64 returns__i64 size_t
c_ssize u64 i64 n__u64 ssize_t
c_off i64 u64 returns__u64 off_t
c_float f64 f32 n__f64 float
c_double f64 f32 returns__f32 double
c_double f64 i64 returns__i64 double
c_double i64 f64 n__i64 double
c_byte i32 u8 n__i32 char
c_port u32 u16 n__u32 port
T
[ "$rows" = 26 ] || fail "26 conversions are asked for, and $rows were"
# (A program that calls the binding: section 8 has one that doesn't.)
program c_int 'n: f64' i32 'println(bound(1.5))'
for cc in gcc clang; do
    command -v "$cc" > /dev/null || continue
    out=$(BLITZ_CC=$cc run) && fail "$cc: built" "$out"
    grep -qE "^main\.blz:2:.*E_EXTERN_SIGNATURE" <<< "$out" || fail "$cc: another finding" "$out"
done
out=$(run --release) && fail "--release: built" "$out"
grep -qE "^main\.blz:2:.*E_EXTERN_SIGNATURE" <<< "$out" || fail "--release: another finding" "$out"
out=$(run --json) && fail "--json: built" "$out"
grep -q '"code":"E_EXTERN_SIGNATURE"' <<< "$out" && grep -q "Write the prototype's type" <<< "$out" && grep -q '"line":2' <<< "$out" \
    || fail "--json: the code, the line and what mends it" "$out"
[ "$(grep -o '"severity":"error"' <<< "$out" | wc -l)" = 1 ] || fail "--json: one wrong number is one finding" "$out"

# 2. <C function> <declared parameter> <declared answer> <argument> <prints>
ccs=(); for cc in gcc clang; do ! command -v "$cc" > /dev/null || ccs+=("$cc"); done
while read -r symbol takes answers arg prints; do
    program "$symbol" "n: $takes" "$answers" "println(bound($arg))"
    for cc in "${ccs[@]}"; do
        out=$(BLITZ_CC=$cc run) || fail "$cc: $symbol($takes) -> $answers was refused" "$out"
        [ "$out" = "$prints" ] || fail "$cc: $symbol($takes) -> $answers prints '$out', and '$prints' is right"
    done
done <<'T'
c_int i32 i32 -7 -7
c_int i32 i64 -7 -7
c_int i16 i32 -7 -7
c_int u8 i32 200 200
c_int i32 f64 -7 -7
c_int bool i32 true 1
c_is i32 bool 1 true
c_uint u32 u32 7 7
c_uint u32 i64 4294967295 4294967295
c_long i64 i64 -7 -7
c_llong i64 i64 -7 -7
c_size u64 u64 7 7
c_ssize i64 i64 -7 -7
c_off i64 i64 -7 -7
c_float f32 f32 1.5 1.5
c_float f32 f64 1.5 1.5
c_double f64 f64 1.5 1.5
c_double f32 f64 1.5 1.5
c_double i32 f64 7 7
c_char char char 97 a
c_schar i8 i8 -7 -7
c_byte u8 u8 200 200
c_port u16 u16 80 80
c_bool bool bool true true
c_level Rank Rank Rank.High High
c_level i32 i32 1 1
c_level u32 u32 1 1
c_level i32 i64 1 1
c_side i32 i32 -1 -1
c_level_int Rank i32 Rank.High 1
T

# 3
program c_mixed 's: *u8, n: i32, p: Pair, t: string, q: *Pair' i32 'const p: Pair = Pair { a: 1, b: 2 }
    println(bound("a".data, 2, p, "xyz", &p))'
sed -i 's/^fn bound/@writes(none) @keeps(none)\nfn bound/; s/own\.h/mixed.h/' main.blz
out=$(run) || fail "numbers beside other types were refused" "$out"
[ "$out" = 104 ] || fail "numbers beside other types print '$out'"
sed -i 's/n: i32, p: Pair/n: i64, p: Pair/' main.blz
out=$(run) && fail "a wrong number beside other types was built" "$out"
grep -q "E_EXTERN_SIGNATURE__bound__n__i64" <<< "$out" || fail "a wrong number beside other types: another finding" "$out"

# 4
program c_put 'n: i64' '' 'bound(7)'
out=$(run) && fail "a command's wrong number was built" "$out"
grep -q "E_EXTERN_SIGNATURE__bound__n__i64" <<< "$out" || fail "a command's wrong number: another finding" "$out"
printf '@extern(header: "own.h")\nfn c_int(n: f64) -> i32 performs unsafe\nend\nstruct Pair\n    a: i32\n    b: i32\nend\nfn main() performs unsafe\n    println(c_int(1.5))\nend\n' > main.blz
out=$(run) && fail "the C function's own name: a wrong number was built" "$out"
grep -qE "^main\.blz:2:.*E_EXTERN_SIGNATURE__c_int__n__f64" <<< "$out" || fail "the C function's own name: another finding" "$out"
program c_sum 'n: i32, more: i64' i32 'println(bound(3, 4))'
out=$(run) && [ "$out" = 3 ] || fail "a variadic function was refused" "$out"
sed -i 's/n: i32, more/n: i64, more/' main.blz
out=$(run) && fail "a variadic function's named number was built" "$out"

# 5
program C_MACRO 'n: f64' i64 'println(bound(-7.9))'
out=$(run) && [ "$out" = -7 ] || fail "a macro under another name is not as it was" "$out"
printf '@extern(header: "own.h")\nfn c_macro(n: f64) -> i64 performs unsafe\nend\nstruct Pair\n    a: i32\n    b: i32\nend\nfn main() performs unsafe\n    println(c_macro(-7.9))\nend\n' > main.blz
out=$(run) && [ "$out" = -7 ] || fail "a macro under its own name is not as it was" "$out"

# 6
program c_int 'n: i64' i32 'println(bound(7))'
from_units() { BLITZ_UNITS=1 BLITZ_UNITS_LOG="$WORK/log" BLITZ_UNIT_CACHE="$WORK/cache" run; }
out=$(from_units) && fail "BLITZ_UNITS=1: built" "$out"
grep -qE "^main\.blz:2:.*E_EXTERN_SIGNATURE__bound__n__i64" <<< "$out" || fail "BLITZ_UNITS=1: another finding" "$out"
if command -v clang > /dev/null; then grep -q "the unit of the C headers does not compile" log || fail "the bindings' unit was taken" "$(cat log)"; fi
sed -i 's/n: i64/n: i32/' main.blz; : > log
out=$(from_units) && [ "$out" = 7 ] || fail "BLITZ_UNITS=1: a right binding was refused" "$out"
if command -v clang > /dev/null; then grep -q "^[0-9]* units, compiled: " log || fail "a program with a binding was not cut into units" "$(cat log)"; fi
printf '@extern(header: "<stdlib.h>", symbol: "abs")\nfn mag(n: %s) -> i32 performs unsafe\nend\n' i32 > right.blz
{ cat right.blz; printf '\nfn main() performs unsafe\n    println(mag(-7))\nend\n'; } > app.blz
sed 's/i32) /f64) /' right.blz > wrong.blz
cp app.blz before.blz
export BLITZ_HOME="$REPO"
h=$("$BLITZC" graph dump app.blz | python3 -c 'import json, sys; print([d["hash"] for d in json.load(sys.stdin)["decls"] if d["id"] == "fn:mag"][0])')
patch() { "$BLITZC" graph patch app.blz --op "replace fn:mag expect=$h payload=$1" 2>&1; }
out=$(patch wrong.blz) && fail "graph patch took a wrong binding" "$out"
grep -q "E_EXTERN_SIGNATURE__mag__n__f64" <<< "$out" && cmp -s app.blz before.blz || fail "graph patch: another finding, or the file changed" "$out"
out=$(patch right.blz) || fail "graph patch refused a right binding" "$out"

# 7. <C function>|<parameters>|<answer>|<its marks>|<call>
cat > pointers.h <<'C'
#include <string.h>
static inline void c_scale(double *out, const long *by) { *out = *out * (double)*by; }
static inline void c_set(int *p) { *p = 7; }
static inline long c_add(const int *p, int n) { long sum = 0; for (int i = 0; i < n; i++) sum += p[i]; return sum; }
C
wrong=0
while IFS='|' read -r symbol params answer marks call; do
    program "$symbol" "$params" "$answer" "mut whole: i64 = -1
    mut part: f64 = 1.5
    $call"
    sed -i "s/^fn bound/$marks\nfn bound/; s/own\\.h/pointers.h/" main.blz
    for cc in "${ccs[@]}" units; do
        if [ $cc = units ]; then out=$(BLITZ_UNITS=1 BLITZ_UNIT_CACHE="$WORK/cache" run) || out="refused $out"; else out=$(BLITZ_CC=$cc run) || out="refused $out"; fi
        [[ "$out" == "refused "* ]] || fail "$cc: $symbol($params) -> $answer, a wrong pointer, was built" "$out"
        [[ "$out" == *"main.blz:3:"*error* ]] && [[ "$out" != *E_EXTERN_SIGNATURE* ]] || fail "$cc: $symbol($params) -> $answer: another finding" "$out"
        wrong=$((wrong + 1))
    done
done <<'T'
c_scale|by: *i64, out: *f64||@writes(out) @keeps(none)|bound(&whole, &part)
c_set|p: *i64||@writes(p) @keeps(none)|bound(&whole)
c_add|p: *i64, n: i32|i64|@writes(none) @keeps(none)|println(bound(&whole, 1))
strlen|s: *f64|u64|@writes(none) @keeps(none)|println(bound(&part))
strchr|s: *u8, c: i32|i64|@writes(none) @keeps(none)|println(bound("a".data, 97))
c_missing|n: i32|i32|@writes(none)|println(bound(1))
T
[ "$wrong" = $((6 * (${#ccs[@]} + 1))) ] || fail "wrong pointers: $wrong"
program c_int 'n: i32' i32 'println(bound(7))'
printf '@extern(header: "own.h", symbol: "c_int")\nfn first(n: f64) -> i32 performs unsafe\nend\n@extern(header: "own.h", symbol: "c_missing")\nfn second(n: i32) -> i32 performs unsafe\nend\nfn main() performs unsafe\n    println(first(1.5) + second(1))\nend\n' > main.blz
out=$(run --json) && fail "--json: a function that isn't there was built" "$out"
[ "$(grep -o '"severity":"error"' <<< "$out" | wc -l)" = 1 ] && grep -q c_missing <<< "$out" || fail "--json: what is wrong besides is told once, before the numbers" "$out"
program c_int 'n: i32' i32 'println(bound(7))'
cp own.h kept.h
printf 'static inline int c_len(double *p) { return (int)__builtin_strlen(p); }
' >> own.h
for cc in "${ccs[@]}"; do ! out=$(BLITZ_CC=$cc run) || fail "$cc: a header whose own C hands on a wrong pointer was built" "$out"; done
{ cat kept.h; printf '#warning a header may say so
#pragma GCC diagnostic error "-Wunused-variable"
static inline int c_idle(void) { int unused; return 1; }
'; } > own.h
for cc in "${ccs[@]}"; do out=$(BLITZ_CC=$cc run) && [ "$out" = 7 ] || fail "$cc: a header's warning is shown, or refused" "$out"; done
cp kept.h own.h

# 8
program c_missing 'n: i32' i32 'println(4)'
for cc in "${ccs[@]}"; do out=$(BLITZ_CC=$cc run) && [ "$out" = 4 ] || fail "$cc: a binding that nothing calls, of a function that isn't there, was refused" "$out"; done
echo "PASS: a number that C would convert and could change is refused at the binding, and every other binding builds"
