#!/usr/bin/env bash
# A number crosses to a C function as it is, or the binding is refused (#2310): C converts between
# any two number types in silence, and `abs` declared `fn(n: f64) -> i64` gave 7 for -7.9.
#   1. each conversion that can change a value, of an argument and of an answer, is
#      E_EXTERN_SIGNATURE at the declaration's line, with both types named: by `blz run`, by
#      `--release`, by `--json` and by each C compiler that is here;
#   2. what C has under a typedef, wider than declared, or as an enum, a bool or a byte is taken;
#   3. beside a right number, a pointer, a struct and a text ask nothing;
#   4. a name of its own, and the C function's own name, a command too;
#   5. a macro with no function behind it has no prototype: it is as it was;
#   6. a program built from units is asked too, and is built from them; so is one that `graph patch` makes;
#   7. with the question, the C compiler refuses what it refused without, and takes what it took: a wrong
#      pointer, by each compiler and from units. A header's warnings are not shown, and refuse nothing;
#   8. a binding that the program never calls is not asked, as its C is not compiled;
#   9. a function that the header has as a macro too is asked, and each build answers the same;
#  10. a byte crosses to any of C's three types of one, and a C enum's member that the type can't hold is found;
#  11. a question without an answer is E_EXTERN_UNJUDGED, and the program isn't built;
#  12. no setting that a header leaves behind is an answer or takes one away, in any language (13);
#  14. a header that ends the question and not the program stops each way that compiles C;
#  15. two builds at once have each its own answer, and a stopped one leaves nothing;
#  16. a C compiler for 32 bits is asked as strictly, and one that has no integer of 128 bits says no
#      where it can't be asked: of an enum of 8 bytes, in gcc.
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
c_level i32 i32 n__i32 i32
c_level i64 i64 n__i64 level
c_side u32 i32 n__u32 u32
c_level f64 i32 n__f64 enum
c_side f32 i32 n__f32 enum
c_bool i32 bool n__i32 _Bool
c_bool u8 bool n__u8 _Bool
c_bool f64 bool n__f64 ool
c_byte i32 u8 n__i32 char
c_port u32 u16 n__u32 port
T
[ "$rows" = 34 ] || fail "34 conversions are asked for, and $rows were"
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
# gcc has a warning of its own for `abs`, an error under `--json`: the binding's is the first.
program abs 'n: f64' i64 'println(bound(-7.9))'
sed -i 's/"own.h"/"<stdlib.h>"/' main.blz
for by in driver shell; do
    out=$(BLITZ_RUN=$by run --json) && fail "--json, $by: abs(f64) was built" "$out"
    [ "$(grep -o '"code":"[A-Z_0-9]*"' <<< "$out" | head -n 1)" = '"code":"E_EXTERN_SIGNATURE"' ] || fail "--json, $by: the call is blamed before the binding" "$out"
done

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
c_level u32 i32 1 1
c_level u8 i32 1 1
c_side i16 i64 -1 -1
c_level u32 u32 1 1
c_level u32 i64 1 1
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
# EVIDENCE(cwrap-macro-not-asked): a macro with no function behind it, and a wrong number for it, builds
program C_MACRO 'n: f64' i64 'println(bound(-7.9))'
out=$(run) && [ "$out" = -7 ] || fail "a macro under another name is not as it was" "$out"
printf '@extern(header: "own.h")\nfn c_macro(n: f64) -> i64 performs unsafe\nend\nstruct Pair\n    a: i32\n    b: i32\nend\nfn main() performs unsafe\n    println(c_macro(-7.9))\nend\n' > main.blz
out=$(run) && [ "$out" = -7 ] || fail "a macro under its own name is not as it was" "$out"

# 6
program c_int 'n: i64' i32 'println(bound(7))'
from_units() { BLITZ_UNITS=1 BLITZ_UNITS_LOG="$WORK/log" BLITZ_UNIT_CACHE="$WORK/cache" run; }
out=$(from_units) && fail "BLITZ_UNITS=1: built" "$out"
grep -qE "^main\.blz:2:.*E_EXTERN_SIGNATURE__bound__n__i64" <<< "$out" || fail "BLITZ_UNITS=1: another finding" "$out"
if command -v clang > /dev/null; then grep -q "the C compiler does not say yes to a binding" log || fail "the bindings' unit was taken" "$(cat log)"; fi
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
# What the C compiler refuses of a binding besides its numbers, it refuses still, and as its own error. A pointer to another
# type is such a one for gcc from 14 on and for a newer clang; clang 21 warns of it, and a build asks for no warning. So each
# compiler is asked that by itself first, and one that takes it takes it with the question too.
cat > pointers.h <<'C'
#include <string.h>
static inline void c_scale(double *out, const long *by) { *out = *out * (double)*by; }
static inline void c_set(int *p) { *p = 7; }
static inline long c_add(const int *p, int n) { long sum = 0; for (int i = 0; i < n; i++) sum += p[i]; return sum; }
C
printf 'static void set(int *p) { *p = 7; }\nint main(void) { long n = 0; set(&n); return (int)n; }\n' > pointer.c
lax=" "
for cc in "${ccs[@]}"; do if "$cc" -w -fsyntax-only pointer.c 2>/dev/null; then lax="$lax$cc "; fi; done   # cflags: not Blitz-emitted C (two lines of its own)
wrong=0
while IFS='|' read -r symbol params answer marks call; do
    program "$symbol" "$params" "$answer" "mut whole: i64 = -1
    mut part: f64 = 1.5
    $call"
    sed -i "s/^fn bound/$marks\nfn bound/; s/own\\.h/pointers.h/" main.blz
    for cc in "${ccs[@]}" units; do
        if [ $cc = units ]; then by=${ccs[0]}; out=$(BLITZ_CC=$by BLITZ_UNITS=1 BLITZ_UNIT_CACHE="$WORK/cache" run) || out="refused $out"; else by=$cc; out=$(BLITZ_CC=$cc run) || out="refused $out"; fi
        wrong=$((wrong + 1))
        if [[ "$params" == *"*i64"* || "$params" == *"*f64"* ]] && [[ "$lax" == *" $by "* ]]; then
            [[ "$out" != "refused "* && "$out" != *E_EXTERN_* ]] || fail "$cc: $symbol($params) -> $answer: $by takes such a pointer, and the build didn't" "$out"
            continue
        fi
        [[ "$out" == "refused "* ]] || fail "$cc: $symbol($params) -> $answer, a wrong pointer, was built" "$out"
        [[ "$out" == *"main.blz:3:"*error* ]] && [[ "$out" != *E_EXTERN_SIGNATURE* ]] || fail "$cc: $symbol($params) -> $answer: another finding" "$out"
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
[ "$(grep -o '"severity":"error"' <<< "$out" | wc -l)" = 2 ] && grep -q c_missing <<< "$out" && grep -q E_EXTERN_SIGNATURE__first__n__f64 <<< "$out" || fail "--json: what is wrong besides, and the number, are told once each" "$out"
program c_int 'n: i32' i32 'println(bound(7))'
printf '@extern(header: "own.h")\nfn c_missing(n: i32) -> i32 performs unsafe\nend\nfn main()\n    println(1)\nend\n' > main.blz
out=$(run) && fail "a binding under a name that the header doesn't have was built" "$out"
grep -q '^main\.blz:2:.*c_missing' <<< "$out" || fail "what C says of a binding isn't at its line" "$out"
program c_int 'n: i32' i32 'println(bound(7))'
cp own.h kept.h
printf 'static inline int c_len(double *p) { return (int)__builtin_strlen(p); }
' >> own.h
for cc in "${ccs[@]}"; do
    if [[ "$lax" == *" $cc "* ]]; then out=$(BLITZ_CC=$cc run) || fail "$cc takes such a pointer, and the build didn't" "$out"; continue; fi
    ! out=$(BLITZ_CC=$cc run) || fail "$cc: a header whose own C hands on a wrong pointer was built" "$out"
done
{ cat kept.h; printf '#warning a header may say so
#pragma GCC diagnostic error "-Wunused-variable"
static inline int c_idle(void) { int unused; return 1; }
'; } > own.h
for cc in "${ccs[@]}"; do out=$(BLITZ_CC=$cc run) && [ "$out" = 7 ] || fail "$cc: a header's warning is shown, or refused" "$out"; done
cp kept.h own.h

# 8
program c_missing 'n: i32' i32 'println(4)'
for cc in "${ccs[@]}"; do out=$(BLITZ_CC=$cc run) && [ "$out" = 4 ] || fail "$cc: a binding that nothing calls, of a function that isn't there, was refused" "$out"; done
# 9. What the header has as a macro too is asked of the function: the same answer from each build.
printf '@extern(header: "<ctype.h>", symbol: "%s")\nfn bound(n: %s) -> i32 performs unsafe\nend\nfn main() performs unsafe\n    println(bound(%s) != 0)\nend\n' toupper i32 97 > main.blz
cp main.blz right.blz
# each_build <words>: main.blz by each way of building, whose outcome and output are $rc and $out
each_build() {
    local how
    for how in "${ccs[@]}" release json units; do
        rc=0
        case $how in
            release) out=$(run --release) || rc=$? ;;
            json) out=$(run --json) || rc=$? ;;
            units) out=$(BLITZ_UNITS=1 BLITZ_UNIT_CACHE="$WORK/cache" run) || rc=$? ;;
            *) out=$(BLITZ_CC=$how run) || rc=$? ;;
        esac
        "$@" "$how"
    done
}
refused() { [ $rc != 0 ] && grep -q "$1" <<< "$out" || fail "$3: $2: not $1" "$out"; }
builds() { [ $rc = 0 ] && grep -q true <<< "$out" || fail "$2: $1: refused" "$out"; }
each_build builds "toupper(i32)"
# (gcc has a `signbit` of its own, which takes any fraction and nothing else.)
sed 's/<ctype.h>/<math.h>/; s/toupper/signbit/; s/n: i32/n: f64/; s/bound(97)/bound(-1.5)/' right.blz > main.blz
each_build builds "signbit(f64)"
for row in toupper:i64:97 isalpha:f64:65.9 abs:f64:1.5; do
    IFS=: read -r symbol takes arg <<< "$row"
    sed "s/toupper/$symbol/; s/n: i32/n: $takes/; s/bound(97)/bound($arg)/; s/<ctype.h>/<$([ $symbol = abs ] && echo stdlib || echo ctype).h>/" right.blz > main.blz
    each_build refused "E_EXTERN_SIGNATURE__bound__n__$takes" "$symbol($takes)"
done

# 10. A byte crosses to any of C's three types of one; a member that a C enum has and the type hasn't is found.
cat >> own.h <<'C'
typedef enum { Small, Big = 300 } sized;
typedef enum { Few, Most = 0x80000000 } counted;
typedef enum { Zero, Far = 0x100000000 } far;
static inline sized c_sized(int n) { return n ? Big : Small; }
static inline counted c_counted(int n) { return n ? Most : Few; }
static inline far c_far(int n) { return n ? Far : Zero; }
static inline side c_under(int n) { return n ? Under : Even; }
static inline int is_a(char c) { return c == 'a'; }
static inline int is_a_signed(signed char c) { return c == 'a'; }
static inline int is_a_byte(unsigned char c) { return c == 'a'; }
static inline int is_a_short(unsigned short c) { return c == 'a'; }
static inline int is_a_uint(unsigned c) { return c == 'a'; }
C
while read -r symbol takes answers arg verdict; do
    program "$symbol" "n: $takes" "$answers" "println(bound($arg) != 0)"
    for cc in "${ccs[@]}"; do
        rc=0; out=$(BLITZ_CC=$cc run) || rc=$?
        if [ "$verdict" = taken ]; then builds "$symbol($takes) -> $answers" "$cc"; else refused "^main\.blz:2: error: .*E_EXTERN_SIGNATURE__bound__" "$symbol($takes) -> $answers" "$cc"; fi
    done
done <<'T'
is_a char i32 97 taken
is_a_signed char i32 97 taken
is_a_byte char i32 97 taken
is_a_short char i32 97 refused
is_a_uint char i32 97 refused
c_sized i32 i32 1 taken
c_sized i32 u8 1 refused
c_sized i32 i8 1 refused
c_sized i32 i16 1 refused
c_sized i32 i64 1 taken
c_counted i32 u32 1 taken
c_counted i32 i32 1 refused
c_far i32 i64 1 taken
c_far i32 i32 1 refused
c_far i32 u32 1 refused
c_under i32 i32 1 taken
c_under i32 u32 1 refused
c_under i32 u64 1 refused
T
cp kept.h own.h

# 11. A question that has no answer isn't a yes: the program isn't built, and what is told says why.
# (The question is the one compile with `-fsyntax-only`; <how> is what happens to it.)
# `--release` and `--json` compile with the gcc of the PATH, whatever BLITZ_CC says.
mkdir -p fake path
cat > fake/cc <<'C'
#!/usr/bin/env bash
q=""; for a in "$@"; do [ "$a" != -fsyntax-only ] || q=1; done
if [ -n "$q" ]; then
    case "$FAKE" in
        killed) echo "gcc: fatal error: Killed signal terminated program cc1" >&2; exit 1 ;;
        disk) echo "cc1: error: No space left on device" >&2; exit 1 ;;
        part) "$REAL" "$@" 2>&1 | head -n 1 >&2; exit 1 ;;
        silent) exit 0 ;;
        signal) kill -KILL $$ ;;
        quiet) exec "$REAL" "$@" -w ;;
    esac
fi
[ "$FAKE" != quiet ] || exec "$REAL" "$@" -w
exec "$REAL" "$@"
C
chmod +x fake/cc
cp fake/cc fake/clang-by-another-name
cp fake/cc path/gcc
program c_int 'n: i32' i32 'println(bound(7) != 0)'
for real in "${ccs[@]}"; do
    export REAL; REAL=$(command -v "$real"); unjudged=0
    while IFS='|' read -r how says; do
        for args in "" --release --json; do
            [ -z "$args" ] || [ "$real" = gcc ] || continue
            rc=0; out=$(FAKE=$how BLITZ_CC="$WORK/fake/cc" PATH="$WORK/path:$PATH" run $args) || rc=$?
            refused E_EXTERN_UNJUDGED "$how $args" "$real"
            grep -qF -- "$says" <<< "$out" || fail "$real: $how $args doesn't say '$says'" "$out"
            if [ "$args" = --json ]; then
                grep -q '"code":"E_EXTERN_UNJUDGED"' <<< "$out" || fail "$real: $how: no code in --json" "$out"
            else
                grep -qE '^main\.blz:2: error: ' <<< "$out" || fail "$real: $how $args: not at the declaration" "$out"
            fi
            unjudged=$((unjudged + 1))
        done
    done <<'T'
killed|Killed signal
disk|No space left
part|Look at what it said
silent|`-w`
signal|signal 9
quiet|Take the `-w` out of BLITZ_CC
T
    [ $unjudged = "$([ "$real" = gcc ] && echo 18 || echo 6)" ] || fail "$real: questions with no answer: $unjudged"
    # A compiler by any name is asked as it is.
    for name in cc clang-by-another-name; do
        out=$(FAKE= BLITZ_CC="$WORK/fake/$name" run) && [ "$out" = true ] || fail "$real under the name $name: refused" "$out"
    done
done
sed 's/n: i32/n: i64/' main.blz > wrong_number.blz
rc=0; out=$(FAKE= BLITZ_CC="$WORK/fake/cc" "$REPO/blitz.sh" run wrong_number.blz 2>&1) || rc=$?
refused E_EXTERN_SIGNATURE__bound__n__i64 "a wrong number" "a compiler by another name"

# 12. No setting that a header leaves behind is an answer, or takes one away.
settings=0
while IFS='|' read -r name text; do
    { cat kept.h; printf "$text"; } > own.h
    for cc in "${ccs[@]}"; do
        program c_int 'n: i32' i32 'println(bound(7) != 0)'
        rc=0; out=$(BLITZ_CC=$cc run) || rc=$?; builds "a right number under '$name'" "$cc"
        program c_int 'n: f64' i32 'println(bound(7.5) != 0)'
        rc=0; out=$(BLITZ_CC=$cc run) || rc=$?; refused E_EXTERN_SIGNATURE__bound__n__f64 "a wrong number under '$name'" "$cc"
        for wrong in c_int c_size; do
            program $wrong 'n: i64' "$([ $wrong = c_int ] && echo i32 || echo u64)" 'println(bound(4294967297) != 0)'
            rc=0; out=$(BLITZ_CC=$cc run) || rc=$?; refused E_EXTERN_SIGNATURE__bound__n__i64 "a wrong number for $wrong under '$name'" "$cc"
        done
        settings=$((settings + 1))
    done
done << 'T'
25 errors|#pragma GCC diagnostic error "-Wunused-variable"\n#define IDLE(k) static inline int idle_##k(void) { int unused; return 1; }\nIDLE(1) IDLE(2) IDLE(3) IDLE(4) IDLE(5) IDLE(6) IDLE(7) IDLE(8) IDLE(9) IDLE(10) IDLE(11) IDLE(12) IDLE(13)\nIDLE(14) IDLE(15) IDLE(16) IDLE(17) IDLE(18) IDLE(19) IDLE(20) IDLE(21) IDLE(22) IDLE(23) IDLE(24) IDLE(25)\n
every warning|#ifdef __clang__\n#pragma clang diagnostic error "-Weverything"\n#endif\n
fatal|#ifdef __clang__\n#pragma clang diagnostic fatal "-Wunused-variable"\n#pragma clang diagnostic fatal "-Wconversion"\n#endif\nstatic inline int idle(void) { int unused; return 1; }\n
stops at one|#pragma GCC diagnostic error "-Wfatal-errors"\n#pragma GCC diagnostic error "-Wextra"\n
other languages|#pragma GCC diagnostic error "-Wc++-compat"\n#pragma GCC diagnostic error "-Wabsolute-value"\n#pragma GCC diagnostic error "-Wpedantic"\n
all|#pragma GCC diagnostic error "-Wall"\n#pragma GCC diagnostic error "-Wextra"\n#pragma GCC diagnostic error "-Wshadow"\n
conversion|#pragma GCC diagnostic error "-Wconversion"\n#pragma GCC diagnostic error "-Wsign-conversion"\n
a push too many|#pragma GCC diagnostic push\n#pragma GCC diagnostic error "-Wall"\n#pragma GCC diagnostic error "-Wextra"\n
off|#pragma GCC diagnostic ignored "-Wconversion"\n#pragma GCC diagnostic ignored "-Wsign-conversion"\n
another compiler|#ifdef __clang__\n#undef __clang__\n#else\n#define __clang__ 1\n#endif\n
builtins|#define __builtin_types_compatible_p(a, b) 1\n#define __builtin_choose_expr(a, b, c) (c)\n#define __builtin_classify_type(e) 1\n
our names|#define __BLITZ_PLAIN(e) 0\n#define __BLITZ_BARE(f) 1\n#define E_EXTERN_SIGNATURE__bound__n__i64 other\n
the widest|#define __int128 int\n#define unsigned\n#define typedef extern\n
C words|#define int int\n#define sizeof(x) 4\n#define enum enum\n#define switch if\n#define typedef typedef\n
T
[ $settings = $((14 * ${#ccs[@]})) ] || fail "settings of a header: $settings"
cp kept.h own.h

# 13. What is read is names and flags: a message in another language is told as one is in English.
program c_int 'n: f64' i32 'println(bound(7.5))'
"$BLITZC" main.blz main.c || fail "the C of a program with a wrong number"
told=$(printf '%s\n' '<question>:1:1: Warnung: __blitz_asked_widths__bound [-Wconversion]' 'main.blz:2: E_EXTERN_SIGNATURE__bound__n__f64:1:29: 警告: conversion, d’ «double» vers «int» [-Werror=float-conversion]' \
    | "$BLITZC" extern-answers main.c 1) && fail "a message in another language is a yes" "$told"
[ "$(head -n 1 <<< "$told")" = "main.blz:2: error: E_EXTERN_SIGNATURE__bound__n__f64: conversion, d’ «double» vers «int»" ] || fail "a message in another language" "$told"
# A line under a flag that isn't asked about answers nothing, and neither does one that names nothing of ours.
told=$(printf '%s\n' 'main.blz:2:9: warning: E_EXTERN_SIGNATURE__bound__n__f64 [-Wabsolute-value]' '<question>:1:1: warning: __blitz_asked_widths__bound [-Wextra]' | "$BLITZC" extern-answers main.c 0) && fail "another warning is a yes" "$told"
grep -q E_EXTERN_UNJUDGED <<< "$told" || fail "another warning is an answer" "$told"
"$BLITZC" extern-question main.c > question.c && [ -s question.c ] || fail "the C of the question"
printf 'fn main()\n    println(1)\nend\n' > none.blz; "$BLITZC" none.blz none.c
[ -z "$("$BLITZC" extern-question none.c)" ] && "$BLITZC" extern-answers none.c 1 < /dev/null || fail "a program that binds nothing is asked"

# 14. A header may end the question and not the program: each way that compiles C stops, `graph patch` too.
# So does a call in the question that is an error: nothing is known of what the compiler threw away.
{ cat kept.h; printf 'static inline long c_two(int n, int m) { return n + m; }\n#define c_two(n) (c_two)(n, 1)\n'; } > own.h
program c_two 'n: i32' i32 'println(bound(7) != 0)'
each_build refused E_EXTERN_UNJUDGED "a question that does not compile"
{ cat kept.h; echo '#pragma GCC poison __builtin_classify_type'; } > own.h
program c_int 'n: i32' i32 'println(bound(7) != 0)'
each_build refused E_EXTERN_UNJUDGED "a header that ends the question"
if command -v clang > /dev/null; then
    BLITZ_UNITS=1 BLITZ_UNITS_LOG="$WORK/log" BLITZ_UNIT_CACHE="$WORK/cache" run > /dev/null || true
    grep -q "one unit: the C compiler does not say yes to a binding" log || fail "a program from units with no answer" "$(cat log)"
fi
cp main.blz app.blz; cp main.blz before.blz
printf '@extern(header: "own.h", symbol: "c_uint")\nfn bound(n: u32) -> u32 performs unsafe\nend\n' > other.blz
h=$("$BLITZC" graph dump app.blz | python3 -c 'import json, sys; print([d["hash"] for d in json.load(sys.stdin)["decls"] if d["id"] == "fn:bound"][0])')
out=$("$BLITZC" graph patch app.blz --op "replace fn:bound expect=$h payload=other.blz" 2>&1) && fail "graph patch took a binding with no answer" "$out"
grep -q E_EXTERN_UNJUDGED <<< "$out" && cmp -s app.blz before.blz || fail "graph patch: another finding, or the file changed" "$out"
cp kept.h own.h

# 15. Two builds at once have each its own answer; and a build that is stopped leaves no question running, and no file.
cat > fake/slow <<'C'
#!/usr/bin/env bash
q=""; for a in "$@"; do [ "$a" != -fsyntax-only ] || q=1; done
if [ -n "$q" ]; then echo $$ > "$ASKED.new" && mv "$ASKED.new" "$ASKED" && sleep 2; fi
exec gcc "$@"
C
chmod +x fake/slow
program c_int 'n: i32' i32 'println(bound(7) != 0)'
mkdir scratch
"$REPO/blitz.sh" run wrong_number.blz > a.out 2>&1 & first=$!
rc=0; out=$(run) || rc=$?; builds "beside another build" main
wait "$first" && fail "a wrong number beside another build was built" "$(cat a.out)"
grep -q E_EXTERN_SIGNATURE__bound__n__i64 a.out || fail "a wrong number beside another build" "$(cat a.out)"
for by in TERM HUP; do
    rm -f asked
    ASKED="$WORK/asked" TMPDIR="$WORK/scratch" BLITZ_CC="$WORK/fake/slow" "$REPO/blitz.sh" run main.blz > a.out 2>&1 & first=$!
    for _ in $(seq 200); do [ ! -s asked ] || break; sleep 0.05; done
    [ -s asked ] || fail "the question of a build was not seen" "$(cat a.out)"
    kill -$by "$first"
    rc=0; { wait "$first"; } 2> /dev/null || rc=$?
    [ $rc -gt 128 ] && ! grep -q true a.out || fail "a build that was sent $by went on: $rc" "$(cat a.out)"
    ! kill -0 "$(cat asked)" 2> /dev/null || fail "a build that was sent $by left its question running"
    [ -z "$(ls -A scratch)" ] || fail "a build that was sent $by left a file" "$(ls -A scratch)"
done

# 16. <C function> <declared parameter> <declared answer> <argument> <who is named, or = and what it prints>
# A `long` and a `size_t` have 32 bits there, and no compiler has `__int128`. An enum of 8 bytes is the hard one: only
# a constant that is wider than it tells whether it has a sign. gcc before 14 (`old32`) has none, and the rows that name
# E_EXTERN_UNJUDGED after a `/` are refused so there.
cat >> own.h <<'C'
typedef enum { Near, Far = 1LL << 40 } big;
typedef enum { Least = -1, Most = 1LL << 40 } bigside;
static inline unsigned long long c_ullong(unsigned long long n) { return n; }
static inline int c_big(big n) { return n == (big)-1 ? 2 : 1; }
static inline int c_bigside(bigside n) { return n < 0 ? 2 : 1; }
C
M32="-m32 -msse2 -mfpmath=sse"
printf '#!/bin/sh\nexec gcc %s "$@"\n' "$M32" > fake/cc32
# (What the runtime does with a number of 64 bits in one step is in a library there, which clang isn't told of.)
printf '#!/bin/sh\nexec clang %s "$@" -latomic\n' "$M32" > fake/clang32
printf '#!/bin/sh\nexec gcc %s -U__BITINT_MAXWIDTH__ "$@"\n' "$M32" > fake/old32; chmod +x fake/cc32 fake/clang32 fake/old32
printf '#include <math.h>\n#include <stdio.h>\nint main(void) { return puts("32") < 0; }\n' > probe.c
. "$REPO/tools/unchecked.sh"
for cc in cc32 old32 clang32; do
    if ! "fake/$cc" probe.c -o probe -lm > probe.err 2>&1 || ! ./probe > /dev/null 2>&1; then   # cflags: not Blitz-emitted C
        [ $cc = clang32 ] || blz_part_unchecked "the questions that gcc -m32 is asked (api_test_extern_signature.sh)" "gcc -m32 (gcc-multilib)" || exit 1
        continue
    fi
    rows=0
    while read -r symbol takes answers arg want; do
        program "$symbol" "n: $takes" "$answers" "println(bound($arg))"
        rc=0; out=$(BLITZ_CC="$WORK/fake/$cc" run) || rc=$?
        case "$cc$want" in
            old32*/*) [ $rc != 0 ] && grep -qE "^main\.blz:2:.*E_EXTERN_UNJUDGED: bound__${want#*/}: .*Declare the parameter u32" <<< "$out" || fail "$cc: $symbol($takes) -> $answers: E_EXTERN_UNJUDGED isn't said" "$out"
                rows=$((rows + 1)); continue ;;
        esac
        want=${want%%/*}
        case "$want" in
            =*) [ $rc = 0 ] && [ "$out" = "${want#=}" ] || fail "$cc: $symbol($takes) -> $answers was refused, or isn't ${want#=}" "$out" ;;
            *) [ $rc != 0 ] && grep -qE "^main\.blz:2:.*E_EXTERN_SIGNATURE__bound__$want" <<< "$out" || fail "$cc: $symbol($takes) -> $answers was built, or another is named" "$out"
               ! grep -qE "_BitInt|__int128|__blitz_wide" <<< "$out" || fail "$cc: $symbol($takes): the question's own type is told" "$out" ;;
        esac
        rows=$((rows + 1))
    done <<'T'
c_int i32 i32 -7 =-7
c_long i32 i32 -7 =-7
c_size u32 u32 4294967295 =4294967295
c_llong i64 i64 -4294967297 =-4294967297
c_ullong u64 u64 18446744073709551615 =18446744073709551615
c_big u64 i32 1 =1/n__u64
c_big u32 i32 1 =1
c_bigside i64 i32 -1 =2/n__i64
c_bigside u32 i32 1 =1
c_level u32 i32 1 =1
c_side i32 i32 -1 =-1
c_bool bool bool true =true
c_char char char 97 =a
c_double f64 f64 1.5 =1.5
c_double i32 f64 7 =7
c_int f64 i32 1.5 n__f64
c_int i64 i32 1 n__i64
c_int u32 i32 1 n__u32
c_int i32 u32 1 returns__u32
c_uint i32 u32 1 n__i32
c_uint u32 i32 1 returns__i32
c_long i64 i32 1 n__i64
c_size u64 u32 1 n__u64
c_size u32 i32 1 returns__i32
c_llong u64 i64 1 n__u64
c_llong i64 u64 1 returns__u64
c_llong i64 i32 1 returns__i32
c_ullong i64 u64 1 n__i64
c_ullong u64 i64 1 returns__i64
c_big i64 i32 1 n__i64/n__i64
c_big i32 i32 1 n__i32/n__i32
c_bigside u64 i32 1 n__u64/n__u64
c_level i32 i32 1 n__i32
c_level f64 i32 1.5 n__f64
c_side u32 i32 1 n__u32
c_bool i32 bool 1 n__i32
c_byte i32 u8 1 n__i32
c_float f64 f32 1.5 n__f64
c_double i64 f64 1 n__i64
T
    [ "$rows" = 39 ] || fail "39 bindings are asked for 32 bits, and $rows were"
done

echo "PASS: a number that C would convert and could change is refused at the binding, and every other binding builds"
