#!/usr/bin/env bash
#
# The names a program's C header may not write are the same from the table as from the texts: src/extern_known.blz, which
# tools/extern_known.py makes before there is a compiler, with the compiler's own registry asked of it (Extern_names), and
# the compiler's reading of std/ and lib/ (Extern_names_read). Asked over the texts as they are, and then over texts with each
# shape a declaration can have and a registry with two functions more, which is no part of the table's sum.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_extern_known.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
# shellcheck source=/dev/null
. "$REPO/tools/cflags.sh"
# Both, as a program of the compiler's own source: a tree of its own (tools/blzc.sh).
mkdir -p "$TMP/r"
cp -r "$REPO/std" "$REPO/lib" "$REPO/src" "$TMP/r/"
cat > "$TMP/r/src/names.blz" <<'BLZ'
import "src/extern_header.blz"
import "std/os.blz"

// `read` tells what the texts give, and `table` what the table does of each word on stdin.
fn main() performs env, fs, stdio
    mut a = Arena.new(4194304)
    defer a.destroy()
    if OS.getArg(&a, 1).eq("read")
        const read = Extern_names_read(&a, "std", "lib")
        if read.ok == false
            println(read.error)
            return
        end
        const names: ExternNames = read.value
        for i in 0 .. names.private.length println(f"private {names.private[i]}") end
        for i in 0 .. names.own.items.length println(f"own {names.own.items[i]}") end
        for i in 0 .. names.open.items.length println(f"open {names.open.items[i]}") end
        return
    end
    const got = Extern_names(&a, "std", "lib")
    if got.ok == false
        println(got.error)
        return
    end
    mut names: ExternNames = got.value
    if names.known == false
        println("the table is of other texts")
        return
    end
    for i in 0 .. names.private.length println(f"private {names.private[i]}") end
    loop
        const word = Stdin.readLine(&a, 256)
        if word.ok == false break end
        if Extern_is_runtimes(&names, word.value)
            println(f"own {word.value}")
        elif Extern_defines(&names, word.value)
            println(f"open {word.value}")
        end
    end
end
BLZ
cd "$TMP/r" || exit 1
bad=0
same() {   # <what>
    python3 "$REPO/tools/extern_known.py" "$TMP/r" || { echo "FAIL: $1: the script makes no table"; exit 1; }
    if ! BLITZ_HOME="$TMP/r" "$REPO/tools/blzc.sh" --c-only "$BLITZC" src/names.blz "$TMP/names.c" > "$TMP/log" 2>&1 \
       || ! gcc $BLZ_CSEM -O1 -w -DBLITZ_UNCONTAINED -I "$REPO/lib" "$TMP/names.c" -o "$TMP/names" -lm -lpthread 2>> "$TMP/log"; then
        head -5 "$TMP/log"; echo "FAIL: $1: the program that reads the names doesn't compile"; exit 1
    fi
    "$TMP/names" read | LC_ALL=C sort > "$TMP/texts"
    # Asked of every word of std/ and lib/, so that a name the table has and shouldn't is met too.
    LC_ALL=C grep -aohE '[A-Za-z0-9_$'$'\x80''-'$'\xff'']+' lib/*.h std/*.blz | LC_ALL=C sort -u > "$TMP/words"
    "$TMP/names" table < "$TMP/words" | LC_ALL=C sort > "$TMP/table"
    if ! diff "$TMP/texts" "$TMP/table" > "$TMP/diff"; then
        echo "FAIL: $1: the texts (<) and the table of tools/extern_known.py (>) give different names"; head -8 "$TMP/diff"; bad=1
    fi
}
same "std/ and lib/ as they are"
total=$(wc -l < "$TMP/texts")
python3 "$REPO/tools/extern_known.py" --check "$REPO" || { echo "FAIL: src/extern_known.blz is stale"; bad=1; }
cat > lib/shapes.h <<'C'
#define SHAPE_MACRO 1
#  define SHAPE_SPACED(x) (x) /* } */
#define SHAPE_PUBLIC 2  // blitz:public
#define SHAPE_LIBC 2  // blitz:libc
static int shape_libc_a, shape_libc_b; /* blitz:libc */ static int shape_beside_libc;
#define SHAPE_JOINED \
    shape_not_defined(1)
#define \
  SHAPE_AFTER_JOIN 3
#undef SHAPE_GONE
static int shape_a = 1, shape_b, *shape_c = &shape_b, shape_d[3] = { 1, 2, 3 };
static int shape_public(void) { int inside = '}'; return inside; }  // blitz:public
static const char* shape_text(const char* shape_param, int n) { /* { */ return "}\"{"; }
static int shape_owned __BLZ_INIT(0), shape_owned_too __BLZ_INIT({1, 2});
static const int* shape_owned_ptr __BLZ_INIT(NULL);
extern int shape_declared;
extern int shape_declared_fn(int);
enum shape_enum { SHAPE_ONE, SHAPE_TWO = 2, SHAPE_THREE };
typedef enum { SHAPE_FOUR = 1 << 2, SHAPE_FIVE } shape_enum_t;
typedef struct shape_struct { int shape_field; struct { int deep; } shape_inner; } shape_struct_t, *shape_struct_p;
union shape_union { int a; float b; };
typedef int (*shape_fn_ptr)(int, char**);
__attribute__((noinline, unused)) static int shape_attr(int a) { if (a) { return (a); } return 0; }
static __thread int shape_thread;
struct shape_forward;
static struct shape_struct shape_instance = { .shape_field = 1 };
#if 0
static int shape_in_if0(void) { return 0; }
#endif
/* static int shape_in_comment; */ static int shape_after_comment;
/* two
   lines */ static int shape_after_lines;  /* blitz:public */
static int
shape_next_line(int x)
{
#define SHAPE_IN_BODY 1
    return x;
}
static int shape_dollar$x, shape_é;
_Static_assert(sizeof(int) == 4, "shape; int shape_quoted(void) {");
C
cat > std/shapes.blz <<'BLZ'
// fn Arena_reset is not declared by a comment
pub fn sqrt_f64(x: f64) -> f64
end
fn
    Arena_destroy(a: *Arena)
end
pub
fn Arena_new(n: i64) -> Arena
end
const s: string = "fn exit("
fn exit(code: i64) end pub fn sleep(ms: i64) end
fn no_builtin_of_that_name() end
fn a_builtin_since_now() end
pub fn shape_thread() end
BLZ
same "each shape of a declaration"
grown=$(wc -l < "$TMP/texts")
[ "$grown" -gt $((total + 30)) ] || { echo "FAIL: the shapes added $((grown - total)) names"; bad=1; }
# A registry with one private function of std/ more, and one that std/ declares `pub` and lib/ defines: the texts are as they
# were, and so is the sum.
sum=$(grep EXTERN_KNOWN_SUM src/extern_known.blz)
sed -i '/^fn CodeGen_is_ffi_builtin(/,/^end/s/case "File_read" /case "a_builtin_since_now" | "shape_thread" | "File_read" /' src/ffi_registry.blz
same "a registry with two functions more"
[ "$sum" = "$(grep EXTERN_KNOWN_SUM src/extern_known.blz)" ] || { echo "FAIL: the registry is in the sum of the texts"; bad=1; }
grep -qx "private a_builtin_since_now" "$TMP/table" && ! grep -qx "own shape_thread" "$TMP/table" \
    || { echo "FAIL: the table's answers don't follow the registry"; bad=1; }
[ "$bad" = 0 ] && echo "OK: $total names of std/ and lib/ and $((grown - total)) of the shapes, the same from the texts and from the table"
exit "$bad"
