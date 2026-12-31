#!/usr/bin/env bash
# A `*u8` handed to a C function that takes a `char *` (#1957). The two point at
# the same bytes, so the C compiler's question about the sign of what a pointer
# points to is not asked of it, under the warning set that `--json` and
# `blz check` compile with. It is still asked of every other pointer of the
# binding, where the C name is a function, and every other question of a wrong
# binding is asked of all.
set -euo pipefail
BLITZC="$(cd -- "$(dirname -- "${1:?usage: $0 <blitzc>}")" && pwd)/$(basename -- "$1")"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
export BLITZ_HOME="$REPO"
WARN="-Werror=pointer-sign -Werror=incompatible-pointer-types -Werror=int-conversion"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/blitz_extern_bytes.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
fail() { echo "FAIL: $1"; if [ $# -gt 1 ]; then echo "$2"; fi; exit 1; }

cat > "$WORK/own.h" <<'C'
#include <stdio.h>
static inline int first(const char* s) { return s[0]; }
static inline int second(const unsigned char* s) { return s[1]; }
static inline int third(const signed char* s) { return s[2]; }
static inline void shown(const char* s) { puts(s); fflush(stdout); }
static inline char* same(char* s) { return s; }
static inline int counted(const char* s, int* n) { *n = 3; return s[0]; }
static inline int* where(char* s, int* n) { return s[0] ? n : n; }
static inline int numbers(int* p) { return p != 0; }
static inline int texts(char** p) { return p != 0; }
#include <string.h>
#define HAS_PREFIX(s, n) ((s)[0] == 'a' && *(n) > 0)
#define begins_a(s, n) ((s)[0] == 'a' && *(n) > 0)
#define KIND_OF(s, n) _Generic((s), unsigned char*: *(n), default: 9)
#define in_main(s) ((s)[0] == 'a' && strcmp(__func__, "main") == 0)
C

# row <name> <ok|a word of gcc's> <the binding's marks and signature> <main's lines>
row() {
    local name=$1 want=$2
    printf '%s\n\nfn main() performs unsafe\n%s\nend\n' "$3" "$4" > "$WORK/$name.blz"
    ( cd "$WORK" && "$BLITZC" run "$name.blz" "$name.c" > "$name.log" 2>&1 ) || fail "$name: refused" "$(cat "$WORK/$name.log")"
    # shellcheck disable=SC2086
    if ( cd "$WORK" && gcc $BLZ_CSEM $WARN -I "$REPO/lib" -I . "$name.c" -o "$name" -lm 2> "$name.gcc" ); then
        [ "$want" = ok ] || fail "$name: gcc took it, and it is wrong"
        [ "$("$WORK/$name")" = "$5" ] || fail "$name: printed otherwise" "$("$WORK/$name")"
    else
        [ "$want" != ok ] || fail "$name: gcc refused it" "$(cat "$WORK/$name.gcc")"
        grep -q -- "$want" "$WORK/$name.gcc" || fail "$name: refused for another reason" "$(cat "$WORK/$name.gcc")"
    fi
}
H='@extern(header: "own.h")
@writes(none) @keeps(none)
fn'
W='@extern(header: "own.h")
@writes(n) @keeps(none)
fn'
row own_name ok "$H first(s: *u8) -> i32 performs unsafe
end" '    println(first("abc".data))' 97
row other_name ok '@extern(header: "own.h", symbol: "first")
@writes(none) @keeps(none)
fn c_first(s: *u8) -> i32 performs unsafe
end' '    println(c_first("abc".data))' 97
row unsigned ok "$H second(s: *u8) -> i32 performs unsafe
end" '    println(second("abc".data))' 98
row signed ok "$H third(s: *u8) -> i32 performs unsafe
end" '    println(third("abc".data))' 99
row command ok "$H shown(s: *u8) performs unsafe
end" '    shown("abc".data)?' abc
row returned ok "$H same(s: *u8) -> *u8 performs unsafe
end" '    println(same("abc".data) == null)' false
row beside_right ok "$W counted(s: *u8, n: *i32) -> i32 performs unsafe
end" '    mut n: i32 = 0
    println(counted("abc".data, &n) + n)' 100
row beside_wrong 'argument 2.*pointer-sign\|argument 2.*signedness' "$W counted(s: *u8, n: *u32) -> i32 performs unsafe
end" '    mut n: u32 = 0
    println(counted("abc".data, &n))'
row returned_wrong 'signedness' "$W where(s: *u8, n: *i32) -> *u32 performs unsafe
end" '    mut n: i32 = 0
    println(where("abc".data, &n) == null)'
row alone_wrong 'signedness' "$H numbers(p: *u32) -> i32 performs unsafe
end" '    mut n: u32 = 0
    println(numbers(&n))'
row bytes_to_numbers 'incompatible pointer type' "$H numbers(p: *u8) -> i32 performs unsafe
end" '    println(numbers("abc".data))'
row to_texts 'incompatible pointer type' "$H texts(p: *u8) -> i32 performs unsafe
end" '    println(texts("abc".data))'
# A macro is any text: it is handed what the binding declares and nothing else, and
# one of the binding's own name stays written at the call.
row macro_other_name ok '@extern(header: "own.h", symbol: "HAS_PREFIX")
@writes(none) @keeps(none)
fn has_prefix(s: *u8, n: *i32) -> i32 performs unsafe
end' '    mut n: i32 = 1
    println(has_prefix("abc".data, &n))' 1
row macro_own_name ok "$H begins_a(s: *u8, n: *i32) -> i32 performs unsafe
end" '    mut n: i32 = 1
    println(begins_a("abc".data, &n))' 1
row macro_generic ok '@extern(header: "own.h", symbol: "KIND_OF")
@writes(none) @keeps(none)
fn kind_of(s: *u8, n: *i32) -> i32 performs unsafe
end' '    mut n: i32 = 4
    println(kind_of("abc".data, &n))' 4
row macro_in_place ok "$H in_main(s: *u8) -> i32 performs unsafe
end" '    println(in_main("abc".data))' 1
echo "PASS: a pointer to bytes meets a C char pointer, and no other sign is let by"
