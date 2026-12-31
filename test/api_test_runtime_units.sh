#!/usr/bin/env bash
# The runtime has one owner in a program of several C units (lib/preamble.h,
# "Whose the runtime is"): an object compiled with BLITZ_UNIT_RUNTIME defines
# it, and a unit compiled with BLITZ_UNIT_PROGRAM defines none of it.
#
# The defect this pins: a variable of the runtime left `static` compiles and
# links in every unit, and each reads its own. An arena made in one unit and
# freed in another would then meet two pools, two generation tables, two locks.
#
# A second one: the owner's names are external, so `Arena_new` or `e_hash` is a
# name a C library can define or want too. The link then refuses the program or
# gives the library the runtime's in silence (lib/preamble_unit_names.h).
#
# Two units, an owner and a static library that defines a text under each name of
# the runtime's C outside `__blitz_` are compiled and linked, plain and in the
# builds that add state of their own; the units at -O2 too, where a function's body is
# inlined into the unit and a `static` in it would come along. The oracle is
#   - the link's map: a unit defines only its own names, and nothing of the
#     owner's is defined twice (the link itself refuses that);
#   - the program: each unit names the same address for a variable, for a
#     constant text the runtime tells apart by its address, and for the `static`
#     inside a function; an arena made in one unit and freed in the other is
#     stale to both, and what runs before main ran once;
#   - the library: each of its names is still the text it defined.
# The units are clang's alone: gcc does not rename a definition, and is refused.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

. "$REPO/tools/unchecked.sh"
if [ "$(uname -s)" != "Linux" ]; then blz_not_here "api_test_runtime_units.sh" "Linux, and this is $(uname -s)"; fi
command -v clang > /dev/null 2>&1 || fail "clang is not installed: a program of several units is compiled with it"
cd "$TMP" || fail "cannot cd to the scratch directory"

printf '#include <preamble.h>\n' > owner.c
cat > one.c <<'C'
#include <preamble.h>
#define __BLZ_CALLS  // (it calls none of these)
#include <preamble_user_ffi.h>
const void* two_place(int k);
string two_text(Arena* a);
void two_free(Arena* a);
const char* lib_lost(void);
const void* one_place(int k) {
    switch (k) {
    case 0: return &__blitz_stopping;
    case 1: return __blitz_cancelled_text;
    case 2: return (const void*)__blitz_grants_top();
    default: return (const void*)Arena_new;
    }
}
int main(void) {
    for (int k = 0; k < 4; k++)
        if (one_place(k) != two_place(k)) { printf("two of %d\n", k); return 1; }
    if (lib_lost()) { printf("the library lost %s\n", lib_lost()); return 1; }
    Arena a = Arena_new(4096);
    string s = two_text(&a);
    printf("%.*s\n", (int)__BLZ_SLEN(s), s.data);
    two_free(&a);
    fflush(stdout);
    __blitz_live_s(s, "one.c:read");
    puts("a stale text was read");
    return 1;
}
C
cat > two.c <<'C'
#include <preamble.h>
#define __BLZ_CALLS  // (it calls none of these)
#include <preamble_user_ffi.h>
const void* two_place(int k) {
    switch (k) {
    case 0: return &__blitz_stopping;
    case 1: return __blitz_cancelled_text;
    case 2: return (const void*)__blitz_grants_top();
    default: return (const void*)Arena_new;
    }
}
string two_text(Arena* a) { return String_new(a, String_from("made in the other unit")); }
void two_free(Arena* a) { Arena_destroy(a); }
C
# The library: the names in one member, what wants them in another. The linker
# takes the first only for a name nothing before it defines.
library() {  # library <lib dir>
    clang $BLZ_CSEM -w -I "$1" -DBLITZ_UNIT_RUNTIME -E owner.c | sed -nE 's/^#pragma redefine_extname ([A-Za-z_0-9]+) .*/\1/p' > names
    [ "$(wc -l < names)" -ge 150 ] || fail "the runtime renames $(wc -l < names) names: the list this test reads is not there"
    sed 's/.*/const char &[] = "&";/' names > names.c
    { echo '#include <string.h>'; sed 's/.*/extern const char &[];/' names; echo 'const char* lib_lost(void) {'
      sed 's/.*/    if (strcmp(\&&[0], "&") != 0) return "&";/' names; echo '    return 0;'; echo '}'; } > ask.c
    rm -f libnames.a
    clang -O0 -w -fno-builtin -c names.c -o names.o && clang -O0 -w -fno-builtin -c ask.c -o ask.o && ar rcs libnames.a ask.o names.o || fail "the library does not build"   # cflags: not Blitz-emitted C
}
library "$REPO/lib"

n=0
units() {  # units <cc> <flags...>
    local cc="$1"; shift
    local how="$cc $*" out rc
    "$cc" $BLZ_CSEM -w -I "$REPO/lib" "$@" -ffunction-sections -fdata-sections -O0 -DBLITZ_UNIT_RUNTIME -c owner.c -o owner.o 2> cc.log || fail "$how: the owner does not compile" "$(head -20 cc.log)"
    for u in one two; do
        "$cc" $BLZ_CSEM -ffunction-sections -fdata-sections -w -I "$REPO/lib" "$@" -DBLITZ_UNIT_PROGRAM -c $u.c -o $u.o 2> cc.log || fail "$how: $u.c does not compile" "$(head -20 cc.log)"
    done
    "$cc" $BLZ_CSEM owner.o one.o two.o -o prog -L. -lnames -lm -lpthread -Wl,-Map=prog.map 2> cc.log || fail "$how: the units do not link" "$(head -20 cc.log)"
    # Each definition has a section of its own, named by it: what the units brought.
    awk '$1 ~ /^\.(text|data|bss|tdata|tbss)\./ { s = $1 } $NF ~ /(^|\/)(one|two)\.o$/ && s != "" { print s, $NF } NF > 1 { s = "" }' prog.map > brought
    grep -q '^\.text\.one_place one\.o$' brought && grep -q '^\.text\.two_text two\.o$' brought || fail "$how: the link map does not name what the units define" "$(head -20 brought)"
    out="$(grep -vE '^\.text\.(unlikely\.|startup\.)?(main|(one|two)_[a-z]+)(\.cold)? ' brought)"
    [ -z "$out" ] || fail "$how: a unit defines what is the runtime's" "$(head -20 <<< "$out")"
    awk '$1 ~ /^\.(text|data|rodata|bss|tdata|tbss)\./ { s = $1 } $NF ~ /(^|\/)owner\.o$/ && s != "" { print s } NF > 1 { s = "" }' prog.map | sort -u > owned
    grep -q '^\.text\.__blitz_rt_Arena_new$' owned || fail "$how: the link map does not name what the owner defines" "$(head -20 owned)"
    out="$(grep -vE '^\.(text|data|data\.rel\.ro|rodata|bss|tdata|tbss)\.(\.L|_+blitz_|_+blz_|str[0-9.]*$|cst)' owned)"
    [ -z "$out" ] || fail "$how: the owner offers the linker a name that is not the runtime's" "$(head -20 <<< "$out")"
    rc=0; out="$(./prog 2> err)" || rc=$?
    [ "$out" = "made in the other unit" ] || fail "$how: the units do not share one runtime (exit $rc)" "$out
$(cat err)"
    [ "$rc" -ne 0 ] && grep -q 'one.c:read' err || fail "$how: a text freed in the other unit was not a named stop (exit $rc)" "$(cat err)"
    n=$((n + 1))
}
units clang -O2
units clang -O0 -DBLITZ_TRACE=1 -DBLITZ_TRACE_ARENAS=1 -DBLITZ_TRACE_CONCURRENCY=1
units clang -O2 -DBLITZ_UNKEPT_RETIRE=1 -DBLITZ_PTR_TAGS=1 -DBLITZ_STOP_CHAIN=1

# Another compiler is told, not given units under the runtime's C names.
if gcc $BLZ_CSEM -w -I "$REPO/lib" -DBLITZ_UNIT_PROGRAM -fsyntax-only two.c 2> cc.log; then fail "gcc compiled a unit"; fi
grep -q 'several C units is compiled with clang' cc.log || fail "gcc refused a unit for another reason" "$(head -20 cc.log)"

# The oracle sees each defect planted in a copy of the runtime.
planted() {  # planted <what the program must say>
    clang $BLZ_CSEM -w -I lib -O0 -DBLITZ_UNIT_RUNTIME -c owner.c -o owner.o && clang $BLZ_CSEM -w -I lib -O0 -DBLITZ_UNIT_PROGRAM -c one.c -o one.o \
        && clang $BLZ_CSEM -w -I lib -O0 -DBLITZ_UNIT_PROGRAM -c two.c -o two.o && clang $BLZ_CSEM owner.o one.o two.o -o prog -L. -lnames -lm -lpthread || fail "the planted runtime does not build"
    out="$(./prog 2> /dev/null)"
    [ "$out" = "$1" ] || fail "a planted defect was not seen: wanted '$1'" "$out"
}
mkdir lib && cp "$REPO"/lib/*.h lib/
sed -i -E 's/^__BLZ_STATE int __blitz_stopping /static int __blitz_stopping /' lib/preamble.h
grep -q '^static int __blitz_stopping ' lib/preamble.h || fail "the runtime no longer declares __blitz_stopping as this test plants it"
planted "two of 0"
cp "$REPO/lib/preamble.h" lib/
# With one name left as it is the link refuses the program; with all, it says nothing.
sed -i '/^#pragma redefine_extname /d' lib/preamble_unit_names.h
cmp -s lib/preamble_unit_names.h "$REPO/lib/preamble_unit_names.h" && fail "the runtime renames nothing, which this test plants"
planted "the library lost $(head -1 names)"
echo "PASS api_test_runtime_units.sh ($n builds, $(wc -l < names) names)"
