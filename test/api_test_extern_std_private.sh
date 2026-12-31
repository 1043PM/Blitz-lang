#!/usr/bin/env bash
# A C header an `@extern` binds may not name what the runtime keeps to itself
# (E_EXTERN_STD_PRIVATE). test_extern_private.blz pins which names; this pins
# what a `rejects` block does not show:
#   1. the error is at the header's file and line, the include that led there
#      followed;
#   2. the guard in the emitted C stops the uses the header's source does not
#      show — a name `##` pastes together, in a function's body and in a macro a
#      binding names; a header an `#include` names through a macro; a `<...>`
#      header, one that un-defines the guard, and a command of a `<...>` header
#      that answers with the runtime's Result;
#   3. the set is std/'s own declarations: a function std/ starts to declare
#      `pub` is a header's to name, with no list to edit;
#   4. and lib/'s own definitions: a name lib/ starts to define, however it is
#      defined, is the runtime's, and one it marks `blitz:public` is a header's.
set -euo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
. "$REPO/tools/cflags.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/blitz_extern_private.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
fail() { echo "FAIL: $1"; if [ $# -gt 1 ]; then echo "$2"; fi; exit 1; }

mkdir -p "$WORK/sys"
cat > "$WORK/main.blz" <<'B'
@extern(header: "bound.h")
fn footprint() -> i64 performs unsafe
end

fn main() performs unsafe
    println(footprint())
end
B

# blitz: compile main.blz to main.c; cc: main.c to an object, `<...>` headers found in sys/.
HOME_DIR="$REPO"
blitz() { (cd "$WORK" && BLITZ_HOME="$HOME_DIR" "$BLITZC" main.blz main.c 2>&1); }
cc() { (cd "$WORK" && C_INCLUDE_PATH="$WORK/sys" gcc $BLZ_CSEM $BLZ_CSIZE -I "$REPO/lib" -O0 -w -c main.c -o main.o 2>&1); }

# --- 1. The header's line -------------------------------------------------
printf '#include "inner.h"\nstatic inline int64_t footprint(void) { return inner(); }\n' > "$WORK/bound.h"
printf '/* two\n   lines */\nstatic inline int64_t inner(void) {\n    return blitz_channel_slab_footprint(0);\n}\n' > "$WORK/inner.h"
if OUT=$(blitz); then fail "a header that names a function private to std/ compiled" "$OUT"; fi
grep -qE "(^|[ /])inner\.h:4: E_EXTERN_STD_PRIVATE: 'blitz_channel_slab_footprint'" <<< "$OUT" \
    || fail "the error is not at the header's file and line (inner.h:4)" "$OUT"

# --- 2. What the source does not show -------------------------------------
# guarded <what> <where the C compiler says it is>: bound.h passes the compiler and
# stops the C one with the same code, its report naming that place (for a pasted
# name gcc puts the line in the notes under the error; in a system header it
# names the function).
guarded() {
    OUT=$(blitz) || fail "$1: expected the header's source to show nothing" "$OUT"
    if OUT=$(cc); then fail "$1: the C compiled" "$OUT"; fi
    grep -q "error: .*E_EXTERN_STD_PRIVATE" <<< "$OUT" && grep -qE "$2" <<< "$OUT" \
        || fail "$1: the C compiler did not report E_EXTERN_STD_PRIVATE at $2" "$OUT"
}
printf '#define PASTE(a, b) a##b\nstatic inline int64_t footprint(void) {\n    return PASTE(blitz_channel_slab_, footprint)(0);\n}\n' > "$WORK/bound.h"
guarded "a pasted name in a function's body" 'bound\.h:3:'
printf '#define PASTE(a, b) a##b\n#define footprint() PASTE(blitz_channel_slab_, footprint)(0)\n' > "$WORK/bound.h"
guarded "a pasted name in a macro the binding names" 'bound\.h:2:'
printf '#define INNER "inner.h"\n#include INNER\nstatic inline int64_t footprint(void) { return inner(); }\n' > "$WORK/bound.h"
guarded "a header included through a macro" 'inner\.h:4:'
cp "$WORK/inner.h" "$WORK/sys/inner_sys.h"
printf '#include <inner_sys.h>\nstatic inline int64_t footprint(void) { return inner(); }\n' > "$WORK/bound.h"
guarded "a name in a <...> header" 'inner_sys\.h: In function'
printf '#undef blitz_channel_slab_footprint\nstatic inline int64_t inner(void) { return blitz_channel_slab_footprint(0); }\n' > "$WORK/sys/inner_sys.h"
guarded "a <...> header that un-defines the guard" "un-defined 'blitz_channel_slab_footprint'"

# A command whose C answers with the runtime's Result, in a header the source does not
# show: its Error would be dropped, so the wrapper refuses it, under any name.
for CLAUSE in '' ', symbol: "footprint"' ; do
    NAME=footprint; [ -z "$CLAUSE" ] || NAME=shown
    printf '@extern(header: "<says_sys.h>"%s)\nfn %s() performs unsafe\nend\n\nfn main() performs unsafe\n    %s()\nend\n' "$CLAUSE" "$NAME" "$NAME" > "$WORK/main.blz"
    printf 'static inline Result_void footprint(void) { return Error_void(String_from("lost")); }\n' > "$WORK/sys/says_sys.h"
    guarded "a command that answers with a Result, bound as $NAME" "footprint.*returns a Result"
    printf 'static inline Result_void says(void) { return Error_void(String_from("lost")); }\n#define footprint() says()\n' > "$WORK/sys/says_sys.h"
    guarded "a macro whose value is a Result, bound as $NAME" "footprint.*returns a Result"
    for C in 'static inline void footprint(void) {}' 'static inline int footprint(void) { return 1; }' '#define footprint() do { } while (0)'; do
        printf '%s\n' "$C" > "$WORK/sys/says_sys.h"
        OUT=$(blitz) && OUT=$(cc) || fail "in a <...> header, bound as $NAME, this does not compile: $C" "$OUT"
    done
done
printf '@extern(header: "bound.h")\nfn footprint() -> i64 performs unsafe\nend\n\nfn main() performs unsafe\n    println(footprint())\nend\n' > "$WORK/main.blz"

# --- 3. The set is std/'s declarations ------------------------------------
# The same header, under a BLITZ_HOME whose std/ declares the function `pub`.
printf 'static inline int64_t footprint(void) { return blitz_channel_slab_footprint(0); }\n' > "$WORK/bound.h"
if OUT=$(blitz); then fail "the header compiled under std/ as it is" "$OUT"; fi
HOME_DIR="$WORK/open"; mkdir -p "$HOME_DIR"
cp -r "$REPO/std" "$REPO/lib" "$HOME_DIR/"
grep -q '^fn blitz_channel_slab_footprint(' "$HOME_DIR/std/concurrency.blz" \
    || fail "std/concurrency.blz no longer declares blitz_channel_slab_footprint without pub; name another function here"
sed -i 's/^fn blitz_channel_slab_footprint(/pub &/' "$HOME_DIR/std/concurrency.blz"
OUT=$(blitz) || fail "a function std/ declares pub is still one a header may not name" "$OUT"
OUT=$(cc) || fail "a function std/ declares pub is still guarded in the emitted C" "$OUT"

# --- 4. The set is lib/'s definitions -------------------------------------
# A copy of lib/ that defines one name more of each shape a definition has.
HOME_DIR="$WORK/home"; mkdir -p "$HOME_DIR"
cp -r "$REPO/std" "$REPO/lib" "$HOME_DIR/"
cat > "$HOME_DIR/lib/preamble_more.h" <<'H'
/* fresh_comment() */
#define fresh_macro(x) \
    fresh_in_macro(x)
static inline __attribute__((unused)) int fresh_fn(int fresh_param) { int fresh_local = fresh_param; return fresh_local; }
static const char *fresh_var = fresh_used, *fresh_second;
static int fresh_array[4] = { fresh_used };
typedef struct fresh_tag { int fresh_field; } fresh_type;
typedef int (*fresh_callback)(int fresh_arg);
enum fresh_enum { fresh_first, fresh_last = 4 };
extern char fresh_linker[];
static int fresh_open;  // blitz:public
H
for NAME in fresh_macro fresh_fn fresh_var fresh_second fresh_array fresh_tag fresh_type fresh_callback fresh_enum fresh_first fresh_last; do
    printf 'static inline int64_t footprint(void) { return sizeof(%s); }\n' "$NAME" > "$WORK/bound.h"
    if OUT=$(blitz); then fail "$NAME, which lib/ defines, is a header's to name" "$OUT"; fi
    grep -q "E_EXTERN_STD_PRIVATE: '$NAME' is the runtime's own" <<< "$OUT" || fail "$NAME: another error" "$OUT"
done
for NAME in fresh_comment fresh_in_macro fresh_param fresh_local fresh_used fresh_field fresh_arg fresh_linker fresh_open; do
    printf 'static inline int64_t footprint(void) { return sizeof(%s); }\n' "$NAME" > "$WORK/bound.h"
    OUT=$(blitz) || fail "$NAME, which lib/ does not define at file scope or marks public, is refused" "$OUT"
done
printf 'static int fresh_unbalanced(void) {\n' > "$HOME_DIR/lib/preamble_more.h"
if OUT=$(blitz); then fail "a lib/ whose braces do not balance was read as if they did" "$OUT"; fi
grep -q "its braces do not balance" <<< "$OUT" || fail "an unbalanced lib/: another error" "$OUT"
echo "OK: E_EXTERN_STD_PRIVATE is at the header's line, the emitted C guards what the source does not show, and the set is std/'s declarations and lib/'s definitions"
