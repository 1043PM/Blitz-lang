#!/usr/bin/env bash
# A program cut into several C units is the program of the one unit
# (src/codegen_units.blz; BLITZ_UNITS_DIR).
#
# One program of three files, with a construct for each way a body or an object
# is shared between units: a generic instance two files use, a closure, a
# spawned function, a constant table, a `static` helper codegen makes, a
# file's grant (a table the runtime knows by address), a `test`-free stop with
# its chain, and an `@extern` header that keeps a count in a `static` of its
# own. It is built as one unit and as units, and:
#   - both print the same and stop at the same line;
#   - the one unit is byte for byte what the compiler writes without the cut;
#   - an edit inside a function changes the text of that file's unit alone, and
#     so does a line added above everything in the file; a field added to a
#     struct changes the units that name it, a `Result` of it included;
#   - nothing the one unit said `static` of is a bare name for the linker: a C
#     library that defines each such name keeps its own.
set -euo pipefail
BLITZC="$(cd -- "$(dirname -- "$1")" && pwd)/$(basename -- "$1")"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
. "$REPO/tools/stop_chain.sh"
export BLITZ_HOME="$REPO"
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
. "$REPO/tools/unchecked.sh"
if [ "$(uname -s)" != "Linux" ]; then blz_not_here "api_test_units_cut.sh" "Linux, and this is $(uname -s)"; fi
command -v clang > /dev/null 2>&1 || fail "clang is not installed: a program of several units is compiled with it"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"

cat > count.h <<'C'
static int64_t count_kept = 0;
static inline int64_t count_up(int64_t n) { count_kept += n; return count_kept; }
C
cat > shapes.blz <<'BLZ'
allow fs path("data/*")

pub enum Side
    Left
    Right
end

pub struct Pair
    a: i64
    b: i64
end

const WEIGHT: i64 = 3

pub generic fn larger<T>(x: T, y: T) -> T
    if x > y return x end
    return y
end

pub fn weigh(p: Pair) -> i64
    const most: i64 = larger(p.a, p.b)
    return most * WEIGHT
end

pub enum Failure
    SideBelowZero
end

pub fn paired(a: i64) -> Result<Pair, Failure.SideBelowZero>
    if a < 0 return Error(Failure.SideBelowZero, "a side below zero") end
    return Ok(Pair { a: a, b: 5 })
end

pub fn side_name(arena: *Arena, s: Side) -> string
    return f"{s}"
end

pub fn data_size(arena: *Arena) -> Result<i64, FsError> performs fs
    return File.size(arena, "data/one.txt")
end
BLZ
cat > counting.blz <<'BLZ'
import "shapes.blz"

@extern(header: "count.h")
fn count_up(n: i64) -> i64 performs unsafe
end

pub fn counted(n: i64) -> i64 performs unsafe
    return count_up(larger(n, 1))
end

pub fn each(v: *Vec<i64>, f: fn(i64) -> void)
    for i in 0 .. v.length
        f(v[i])
    end
end
BLZ
cat > prog.blz <<'BLZ'
import "std/concurrency.blz"
import "shapes.blz"
import "counting.blz"

fn send_all(ch: Channel<i64>, n: i64) -> Result<void> performs sync
    for i in 0 .. n
        ch.send(i)?
    end
    return Ok()
end

fn main() performs unsafe, fs, sync, stdio
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(4)
    v.push(9)
    mut sum: i64 = 0
    each(&v, fn(x: i64) -> void sum = sum + x end)
    println(sum)
    println(weigh(paired(2)?))
    println(side_name(ambient, Side.Right))
    println(counted(5))
    println(counted(0) + larger(1, 2))
    println(data_size(ambient) ?? -1)
    const ch: Channel<i64> = Channel.new(ambient, 2)
    spawn(ambient) send_all(ch, 3)
    mut got: i64 = 0
    for i in 0 .. 3
        got = got + (ch.recv(ambient) ?? 100)
    end
    println(got)
    println(v[sum])
end
BLZ
mkdir data && printf 'four' > data/one.txt

CC=(clang $BLZ_CSEM $BLZ_CSIZE -O0 $BLZ_CCHAIN -w -I "$REPO/lib" -I "$TMP")
emit() {  # emit <units dir> <out.c>
    rm -rf "$1" && mkdir "$1"
    BLITZ_UNITS_DIR="$TMP/$1" "$BLITZC" run prog.blz "$2" > fe.log 2>&1 || fail "the compiler refused the program" "$(cat fe.log)"
    [ -f "$1/manifest" ] || fail "the program was not cut"
}
"$BLITZC" run prog.blz plain.c > fe.log 2>&1 || fail "the compiler refused the program" "$(cat fe.log)"
emit u one.c
cmp plain.c one.c || fail "the cut changes the one unit"
n=$(grep -c '^unit ' u/manifest)
for f in shapes.blz counting.blz prog.blz; do grep -q "^unit [0-9]* $f\$" u/manifest || fail "$f has no unit" "$(cat u/manifest)"; done

"${CC[@]}" $BLZ_CSEM one.c -o one -lm -lpthread 2> cc.log || fail "the one unit does not build" "$(head -20 cc.log)"
units() {  # units <dir> <bin> <libs...>
    local d="$1" bin="$2" k; shift 2
    "${CC[@]}" $BLZ_CSEM -ffunction-sections -fdata-sections -DBLITZ_UNIT_RUNTIME -x c -c "$d/prefix.h" -o "$d/rt.o" 2> cc.log || fail "the runtime's owner does not compile" "$(head -20 cc.log)"
    for ((k = 0; k < n; k++)); do
        { printf '#include "prefix.h"\n'; cat "$d/u$k.c"; } > "$d/c$k.c"
        "${CC[@]}" $BLZ_CSEM -ffunction-sections -fdata-sections -DBLITZ_UNIT_PROGRAM -I "$d" -c "$d/c$k.c" -o "$d/c$k.o" 2> cc.log || fail "unit $k does not compile" "$(head -20 cc.log)"
    done
    "${CC[@]}" $BLZ_CSEM "$d/rt.o" "$d"/c*.o -o "$bin" "$@" -lm -lpthread -Wl,-Map="$d/map" 2> cc.log || fail "the units do not link" "$(head -20 cc.log)"
}
units u many
# What a program writes to is one object: one that two units define is two, and
# each unit reads its own. Asked of the link, where each has a section of its
# name, and not of how the emitter names it (`.data.rel.ro` is constant).
state() { grep -oE '^ \.(data|bss|tdata|tbss)\.[A-Za-z_][A-Za-z0-9_.]*' "$1" | grep -vE '^ \.data\.rel\.(ro|local)(\.|$)' | sort; }
state u/map > state.u
[ -s state.u ] || fail "no unit has an object with state: the link's map says nothing this can read"
[ -z "$(uniq -d state.u)" ] || fail "an object with state is defined in two units" "$(uniq -d state.u)"

said() {  # said <bin>: what it prints, and its stop with the chain named
    rm -f side
    local rc=0
    BLITZ_CRASH_FILE="$TMP/side" "./$1" > out 2> err || rc=$?
    blz_stop_chain "$1" "$TMP/side" 2>> err || true
    cat out err; echo "exit $rc"
}
want="$(said one)"
[ "$(head -7 <<< "$want" | tr '\n' ' ')" = "13 15 Right 5 8 4 3 " ] || fail "the program does not say what this test reads" "$want"
grep -q 'prog.blz:' <<< "$want" || fail "the stop does not name its line" "$want"
got="$(said many)"
[ "$got" = "$want" ] || fail "the units say something else" "$(diff <(echo "$want") <(echo "$got"))"

# Units that cannot be written are not a program that cannot be compiled.
mkdir full && ln -s /dev/full full/u1.c
BLITZ_UNITS_DIR="$TMP/full" "$BLITZC" run prog.blz full.c > full.err 2>&1 || fail "units that cannot be written fail the compile" "$(cat full.err)"
cmp -s one.c full.c || fail "the one unit is another when the units cannot be written"
[ ! -e full/manifest ] || fail "units that were not all written have a manifest"

# The units in the folder are those of the program the command was given. A test's
# `rejects` blocks are compiled before it: none leaves a unit, nor a manifest, which
# a program that is not cut would then be built from.
rm -rf r && mkdir r
BLITZ_UNITS_DIR="$TMP/r" "$BLITZC" run "$REPO/test/test_fstring_rejects.blz" r.c > fe.log 2>&1 || fail "the compiler refused a test with \`rejects\` blocks" "$(cat fe.log)"
[ "$(grep -c '^unit ' r/manifest)" = "$(ls r/u*.c | wc -l)" ] || fail "a \`rejects\` block's compile left units beside the program's" "$(cat r/manifest; ls r)"
# A manifest that was there is not written into: it is gone before anything else is done.
rm -rf r && mkdir r && echo "of another compile" > other && ln -s ../other r/manifest
BLITZ_UNITS_DIR="$TMP/r" "$BLITZC" run prog.blz r.c > fe.log 2>&1 || fail "the compiler refused the program" "$(cat fe.log)"
[ "$(cat other)" = "of another compile" ] && cmp -s r/manifest u/manifest || fail "the manifest that was there before outlives the start of a compile"

# Which units an edit changes.
changed() {  # changed <what> <file>...: the units of those, in the manifest's order, differ from the first cut's
    local k name diff="" what="$1"; shift
    emit e edit.c
    cmp -s u/manifest e/manifest && cmp -s u/prefix.h e/prefix.h || fail "$what: the units are others" "$(diff u/manifest e/manifest)"
    while read -r _ k name; do cmp -s "u/u$k.c" "e/u$k.c" || diff="$diff$name "; done < <(grep '^unit ' u/manifest)
    [ "$diff" = "$* " ] || fail "$what changed the units of: ${diff:-none}; wanted $*"
}
cp shapes.blz shapes.kept
sed -i 's/larger(p.a, p.b)/larger(p.b, p.a)/' shapes.blz
changed "an edit inside a function" shapes.blz
{ echo "// a line above everything"; cat shapes.kept; } > shapes.blz
changed "a line added to a file" shapes.blz
# `Result<Pair>` holds a Pair: it is in the units that name one, and in no other. The bindings' unit sets aside
# every word the program's C declares while a header is read, a field's name too.
sed 's/^    b: i64$/&\n    c: i64 = 0/' shapes.kept > shapes.blz
changed "a field added to a struct" "(extern)" prog.blz shapes.blz
cp shapes.kept shapes.blz

# The names that the author wrote, defined by a library beside it.
grep -hoE '\b__blitz_own_[A-Za-z_0-9]+' u/u*.c | sed 's/^__blitz_own_//' | sort -u > names
[ -s names ] || fail "the units have no function of the program's: the test reads nothing"
sed 's/.*/const char &[] = "&";/' names > names.c
{ echo '#include <string.h>'; sed 's/.*/extern const char &[];/' names; echo 'const char* lib_lost(void) {'
  sed 's/.*/    if (strcmp(\&&[0], "&") != 0) return "&";/' names; echo '    return 0;'; echo '}'; } > ask.c
clang -O0 -w -fno-builtin -c names.c -o names.o && clang -O0 -w -fno-builtin -c ask.c -o ask.o   # cflags: not Blitz-emitted C
rm -f libnames.a; ar rcs libnames.a ask.o names.o
printf '#include <stdio.h>\nextern const char* lib_lost(void);\n__attribute__((constructor)) static void asked(void) { const char* n = lib_lost(); if (n) { printf("the library lost %%s\\n", n); } }\n' >> u/prefix.h
units u asking -L. -lnames 
got="$(said asking)"
[ "$got" = "$want" ] || fail "a name of the program reached a C library" "$(diff <(echo "$want") <(echo "$got"))"
echo "PASS api_test_units_cut.sh ($n units, $(wc -l < names) names)"
