#!/usr/bin/env bash
# The library is the compiler's own: `$BLITZ_HOME`'s, or the one that its binary
# lies beside, from any working directory (#2278). A folder of the program's that
# is called std/ stands in for it nowhere, and `import "std/x.blz"` has one meaning.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_library_place.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
unset BLITZ_HOME
BAD=0
bad() { BAD=$((BAD + 1)); echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2" | cut -c1-400 | sed -n 1,8p; return 0; }

# at <folder> <home or -> <compiler> <args...>: OUT and RC of that compile.
at() {
    local folder=$1 home=$2; shift 2
    if [ "$home" = - ]; then OUT=$(cd "$folder" && timeout 60 "$@" 2>&1); else OUT=$(cd "$folder" && BLITZ_HOME="$home" timeout 60 "$@" 2>&1); fi
    RC=$?
}
takes() { [ "$RC" = 0 ] || bad "$1" "$OUT"; }
says() { if [ "$RC" = 0 ] || ! grep -qF -- "$2" <<< "$OUT"; then bad "$1" "$OUT"; fi; }

P="$TMP/p"; mkdir -p "$P/std" "$P/src" "$TMP/else"
printf 'fn main()\n    println("hi")\nend\n' > "$P/a.blz"

# ── A folder that a project calls std/ ───────────────────────────────────────
at "$P" "$REPO" "$BLITZC" run a.blz a.c
takes "a project with an empty folder std/ does not compile"
# A changed module of the prelude, which nothing asked for by name.
sed 's/^pub fn String_endsWith(/pub fn String_endsWithOther(/' "$REPO/std/string.blz" > "$P/std/string.blz"
printf 'fn main()\n    println("ab".endsWith("b"))\nend\n' > "$P/ends.blz"
at "$P" "$REPO" "$BLITZC" run ends.blz e.c
takes "a project's std/string.blz stood in for the library's"
printf 'fn main()\n    println("ab".endsWithOther("b"))\nend\n' > "$P/other.blz"
at "$P" "$REPO" "$BLITZC" run other.blz e.c
[ "$RC" != 0 ] || bad "a program was checked against its own project's std/string.blz"

# A module that the library doesn't have is the project's, and has no right of std/'s.
printf 'pub fn own() -> i64\n    return 7\nend\n' > "$P/std/own.blz"
printf 'import "std/own.blz"\n\nfn main()\n    println(own())\nend\n' > "$P/own.blz"
at "$P" "$REPO" "$BLITZC" run own.blz o.c
takes "a project's module std/own.blz, which the library has none of, is not found"
printf 'pub fn own() -> i64\n    mut v: Vec<i64> = Vec.new(ambient, 1)\n    v.length = 7\n    return v.length\nend\n' > "$P/std/own.blz"
at "$P" "$REPO" "$BLITZC" run own.blz o.c
says "a project's folder std/ has the right to write the library's structs" "E_READONLY_FIELD"

# ── One line, two files ──────────────────────────────────────────────────────
printf 'pub fn mine() -> i64\n    return 5\nend\n' > "$P/std/math.blz"
printf 'import "std/math.blz"\n\nfn main()\n    println(4.0.sqrt())\nend\n' > "$P/src/lib.blz"
printf 'import "./std/math.blz"\n\nfn main()\n    println(mine())\nend\n' > "$P/src/mine.blz"
cp "$P/src/lib.blz" "$P/src/mine.blz" "$P/"; cp "$P/src/lib.blz" "$TMP/else/"
for f in lib.blz src/lib.blz "$P/lib.blz"; do
    at "$P" "$REPO" "$BLITZC" run "$f" l.c
    says "import \"std/math.blz\" in $f, where the project has that file, is not refused" ".blz:1: E_IMPORT_TWO_FILES: \`std/math.blz\` is a module of the standard library"
    grep -qF 'write `import "./std/math.blz"`' <<< "$OUT" || bad "the refusal in $f does not say how to name the project's file" "$OUT"
done
for f in mine.blz src/mine.blz; do
    at "$P" "$REPO" "$BLITZC" run "$f" m.c
    takes "the line that the refusal gives does not reach the project's file from $f"
done
# Beside the file, from another folder.
at "$TMP/else" "$REPO" "$BLITZC" run "$P/lib.blz" l.c
says "the file beside the program is no second meaning from another folder" "E_IMPORT_TWO_FILES"
# A path with `..` in it names no module: this one is the project's, though the library's tree has such a file too.
UP="$TMP/up"; mkdir -p "$UP/std" "$TMP/uphome"; cp -r "$REPO/std" "$REPO/lib" "$TMP/uphome/"
printf 'pub fn whose() -> i64\n    return 1\nend\n' > "$TMP/uphome/zed.blz"
printf 'pub fn whose_here() -> i64\n    return 2\nend\n' > "$UP/zed.blz"
printf 'import "std/../zed.blz"\n\nfn main()\n    println(whose_here())\nend\n' > "$UP/up.blz"
at "$UP" "$TMP/uphome" "$BLITZC" run up.blz u.c
takes "a path that goes through std/ and out of it is taken for a module of the library"
# A path that begins with a dot is the program's, and is not looked for in the library's tree.
at "$TMP" "$REPO" "$BLITZC" run p/src/mine.blz m.c
says "import \"./std/math.blz\", whose file isn't there from this folder, is answered with the library's" "E_IMPORT_NOT_FOUND"
# A copy of the module, the same to the byte, is the module; with one byte more it is another file.
SAME="$TMP/same"; mkdir -p "$SAME/std" "$SAME/lib"; cp "$REPO/std/math.blz" "$SAME/std/"; cp "$P/src/lib.blz" "$SAME/"
at "$SAME" "$REPO" "$BLITZC" run lib.blz l.c
takes "a copy of the library's own module is a second meaning"
# In a checkout of Blitz the refusal names the driver of that tree, to whom it belongs.
touch "$SAME/lib/preamble.h" "$SAME/blitz.sh"; printf '\n' >> "$SAME/std/math.blz"
at "$SAME" "$REPO" "$BLITZC" run lib.blz l.c
says "in a checkout of Blitz the refusal does not name its ./blitz.sh" "If this is your checkout of Blitz, its own driver, \`$SAME/blitz.sh\`, reads its own library."
says "in a checkout of Blitz the refusal gives no line that a stranger's project can use" 'write `import "./std/math.blz"`'
# Every spelling, in every place: which file a line names is one rule (Parser_import_resolution).
# The module `zed` of the library says LIBRARY, a program's file of that name OWN; the library has no `own`.
H="$TMP/home"; mkdir -p "$H"; cp -r "$REPO/std" "$REPO/lib" "$H/"
printf 'pub fn who() -> string\n    return "it is the LIBRARY"\nend\n' > "$H/std/zed.blz"
G="$TMP/grid"; mkdir -p "$G/away"
# place <name> <bytes of its std/zed.blz: own, same or ->: a project whose files are at $AT.
place() {
    AT="$G/$1"; mkdir -p "$AT/sub" "$AT/src"
    if [ "$1" = package ]; then
        printf '[package]\nname = "app"\nversion = "0.1.0"\nblitz = "0.13"\n\n[deps]\nfoo = "1.0.0"\n' > "$AT/blitz.toml"
        printf '[foo]\nversion = "1.0.0"\nsha256 = "%064d"\nsource = "x"\n\n' 0 > "$AT/blitz.lock"
        AT="$AT/.blitz/pkg/foo-1.0.0"; mkdir -p "$AT/sub" "$AT/src"
        printf '[package]\nname = "foo"\nversion = "1.0.0"\nblitz = "0.13"\n' > "$AT/blitz.toml"
    fi
    [ "$2" = - ] && return 0
    mkdir -p "$AT/std"; printf 'pub fn who() -> string\n    return "it is the program'"'"'s OWN"\nend\n' > "$AT/std/own.blz"
    if [ "$2" = same ]; then cp "$H/std/zed.blz" "$AT/std/"; else cp "$AT/std/own.blz" "$AT/std/zed.blz"; fi
}
place project own; place package own; place clone same; place none -
TWO=E_IMPORT_TWO_FILES; NO=E_IMPORT_NOT_FOUND
# The place, the importing file, what it writes, and the answer: from the place's own folder, and from another.
while read -r where file line here away; do
    [ -n "$where" ] || continue
    AT="$G/$where"; import="$AT/$file"; use="$file"
    [ "$where" = package ] && { import="$AT/.blitz/pkg/foo-1.0.0/$file"; use="foo/$file"; }
    printf 'import "%s"\n\npub fn ask() -> string\n    return who()\nend\n' "$line" > "$import"
    printf 'import "%s"\n\nfn main()\n    println(ask())\nend\n' "$use" > "$AT/main.blz"
    for from in "$AT $here" "$G/away $away"; do
        want=${from##* }; row="$where, $file, import \"$line\", from ${from%% *}"
        rm -f "$AT/m.c"; at "${from%% *}" "$H" "$BLITZC" run "$AT/main.blz" "$AT/m.c"
        case $want in
            E_*) says "$row: not $want" "$want" ;;
            *) takes "$row: refused"
               [ "$(grep -oE 'it is the (LIBRARY|program.s OWN)' "$AT/m.c" 2>/dev/null | grep -oE '[A-Z]{3,}' | sort -u)" = "$want" ] || bad "$row: not $want" ;;
        esac
        # The library has it, and the program doesn't: the message gives the line that reaches it.
        [ "$want" != "$NO" ] || [ "${line##*/}" != zed.blz ] || grep -qF 'write `import "std/zed.blz"`' <<< "$OUT" || bad "$row: the message doesn't give the library's line" "$OUT"
    done
done << ROWS
project a.blz std/zed.blz $TWO $TWO
project a.blz ./std/zed.blz OWN OWN
project a.blz sub/../std/zed.blz OWN OWN
project a.blz std/../std/zed.blz OWN OWN
project a.blz std/./zed.blz OWN OWN
project a.blz ../project/std/zed.blz OWN OWN
project sub/a.blz std/zed.blz $TWO LIBRARY
project sub/a.blz ./std/zed.blz OWN $NO
project sub/a.blz ../std/zed.blz OWN OWN
project a.blz std/own.blz OWN OWN
project a.blz ./std/own.blz OWN OWN
project sub/a.blz std/own.blz OWN $NO
package a.blz std/zed.blz OWN OWN
package a.blz ./std/zed.blz OWN OWN
package a.blz sub/../std/zed.blz OWN OWN
package a.blz std/../std/zed.blz OWN OWN
package a.blz std/own.blz OWN OWN
package sub/a.blz std/zed.blz LIBRARY LIBRARY
package sub/a.blz ../std/zed.blz OWN OWN
package sub/a.blz ./std/zed.blz $NO $NO
clone a.blz std/zed.blz LIBRARY LIBRARY
clone a.blz ./std/zed.blz LIBRARY LIBRARY
clone a.blz sub/../std/zed.blz LIBRARY LIBRARY
clone a.blz std/../std/zed.blz LIBRARY LIBRARY
clone sub/a.blz std/zed.blz LIBRARY LIBRARY
clone sub/a.blz ../std/zed.blz LIBRARY LIBRARY
clone sub/a.blz ./std/zed.blz LIBRARY $NO
none a.blz std/zed.blz LIBRARY LIBRARY
none a.blz ./std/zed.blz $NO $NO
none a.blz ../std/zed.blz $NO $NO
none a.blz sub/../std/zed.blz $NO $NO
none a.blz std/../std/zed.blz $NO $NO
none sub/a.blz ../std/zed.blz $NO $NO
none a.blz std/own.blz $NO $NO
none a.blz ./std/own.blz $NO $NO
ROWS
# A package that has no such file means the library's, also where the project around it, in whose folder it is compiled, has one.
AT="$G/package"; mkdir -p "$AT/std"; cp "$G/project/std/zed.blz" "$AT/std/"
printf 'import "std/zed.blz"\n\npub fn ask() -> string\n    return who()\nend\n' > "$AT/.blitz/pkg/foo-1.0.0/sub/a.blz"
printf 'import "foo/sub/a.blz"\n\nfn main()\n    println(ask())\nend\n' > "$AT/main.blz"
rm -f "$AT/m.c"; at "$AT" "$H" "$BLITZC" run main.blz m.c
takes "a package that means the library's std/zed.blz is refused for the project's"
grep -q 'it is the LIBRARY' "$AT/m.c" 2>/dev/null || bad "a package that means the library's std/zed.blz takes the project's"
rm "$AT/std/zed.blz"
# A copy of the module is the module however two files of one program write it: each declaration is there once.
AT="$G/clone"
for one in std/zed.blz ./std/zed.blz ../clone/std/zed.blz; do
    for two in std/zed.blz ../std/zed.blz ../sub/../std/zed.blz; do
        printf 'import "%s"\n\npub fn ask() -> string\n    return who()\nend\n' "$one" > "$AT/a.blz"
        printf 'import "%s"\n\npub fn also() -> string\n    return who()\nend\n' "$two" > "$AT/sub/b.blz"
        printf 'import "a.blz"\nimport "sub/b.blz"\n\nfn main()\n    println(ask())\n    println(also())\nend\n' > "$AT/main.blz"
        at "$AT" "$H" "$BLITZC" run main.blz m.c
        takes "a copy of a module is there twice, by \"$one\" and \"$two\""
    done
done
# A package's own file has no right of the library's, by the path that is the library's in a program.
AT="$G/package/.blitz/pkg/foo-1.0.0"
printf 'pub fn who() -> string\n    mut v: Vec<i64> = Vec.new(ambient, 1)\n    v.length = 7\n    return "x"\nend\n' > "$AT/std/zed.blz"
printf 'import "std/zed.blz"\n\npub fn ask() -> string\n    return who()\nend\n' > "$AT/a.blz"
printf 'import "foo/a.blz"\n\nfn main()\n    println(ask())\nend\n' > "$G/package/main.blz"
at "$G/package" "$H" "$BLITZC" run main.blz m.c
says "a package's file std/zed.blz has the right to write the library's structs" "E_READONLY_FIELD"
# What a path with a dot in it doesn't find isn't looked for in the library's tree, also outside its std/.
printf 'pub fn who() -> string\n    return "x"\nend\n' > "$H/zed.blz"
for line in ./zed.blz lib/../zed.blz std/../zed.blz; do
    printf 'import "%s"\n\nfn main()\n    println(who())\nend\n' "$line" > "$G/none/main.blz"
    at "$G/none" "$H" "$BLITZC" run main.blz m.c
    says "import \"$line\" is answered from the library's tree" "$NO"
done
# What a program means does not hang on the folder it is compiled in.
at "$P" "$REPO" "$BLITZC" run "$TMP/else/lib.blz" l.c
takes "a program from elsewhere takes a second meaning from the working directory"
# The project's file, in a hint, by the line that reaches it.
printf 'pub fn own() -> i64\n    return 7\nend\n' > "$P/std/own.blz"
printf 'import "./std/math.blz"\n\npub fn help() -> i64\n    return mine()\nend\n' > "$P/helper.blz"
printf 'import "std/own.blz"\nimport "helper.blz"\n\nfn main()\n    println(mine() + own() + help())\nend\n' > "$P/hint.blz"
at "$P" "$REPO" "$BLITZC" run hint.blz h.c
says "a hint names the project's file by a line that is refused" 'Add `import "./std/math.blz"`'

# ── Where the library is ─────────────────────────────────────────────────────
# The binary's folder: build/ of a checkout or a release, or one that holds std/.
T="$TMP/tree"; mkdir -p "$T/build" "$TMP/bin"
cp -r "$REPO/std" "$REPO/lib" "$T/"; cp "$BLITZC" "$T/build/blitzc"; cp "$BLITZC" "$T/blitzc"
printf '\npub const OF_THE_TREE: i64 = 1\n' >> "$T/std/io.blz"
printf 'fn main()\n    println(OF_THE_TREE)\nend\n' > "$P/tree.blz"
ln -s "$T/build/blitzc" "$TMP/bin/linked"
for how in "$T/build/blitzc" "$T/blitzc" ../tree/build/blitzc "$TMP/bin/linked"; do
    at "$P" - "$how" run tree.blz t.c
    takes "$how, with no BLITZ_HOME, does not find its library"
done
at "$P" - env PATH="$TMP/bin:$PATH" linked run tree.blz t.c
takes "a compiler found on the PATH, with no BLITZ_HOME, does not find its library"
# A compiler that was put into a project: its own folder is the library's tree, whatever the project calls std/.
IN="$TMP/in"; mkdir -p "$IN/tool" "$IN/std" "$IN/lib"; cp -r "$REPO/std" "$REPO/lib" "$IN/tool/"; cp "$BLITZC" "$IN/tool/blitzc"
cp "$REPO"/std/*.blz "$IN/std/"; touch "$IN/lib/preamble.h"; printf '\npub const OF_THE_PROJECT: i64 = 1\n' >> "$IN/std/io.blz"
printf 'fn main()\n    println(OF_THE_PROJECT)\nend\n' > "$IN/bad.blz"; cp "$P/a.blz" "$IN/"
at "$IN" - ./tool/blitzc run bad.blz b.c
says "a compiler in a project took the project's std/ for the library" "E_UNDECLARED"
# ... whose modules differ from the library's, and are no second meaning of what the library itself imports.
printf '\n' >> "$IN/std/vec.blz"
at "$IN" - ./tool/blitzc run a.blz a.c
takes "a module of the library is refused for the project's file of its name"
# With no std/ of its own it takes no folder that is only called so.
mv "$IN/tool/std" "$IN/tool/away"; rm "$IN/lib/preamble.h"
at "$IN" - ./tool/blitzc run a.blz a.c
says "a folder std/ with no lib/ beside it was taken for the library" "neither the folder of this compiler, \`$IN/tool\`"
# A relative entry of PATH says no folder, and the message says so.
at "$TMP/bin" - env PATH=".:$PATH" bash -c 'exec linked run "$0" x.c' "$P/a.blz"
says "a compiler found by a relative entry of PATH gives a false reason" "can't tell its own folder"
# BLITZ_HOME is asked first, and alone.
at "$P" "$REPO" "$T/build/blitzc" run tree.blz t.c
[ "$RC" != 0 ] || bad "the binary's folder was asked before BLITZ_HOME"
mkdir "$TMP/none"
at "$P" "$TMP/none" "$T/build/blitzc" run a.blz a.c
says "a BLITZ_HOME that holds no std/ was answered with another library" "E_PRELUDE_MISSING"
at "$T" "$TMP/none" "$BLITZC" run "$P/a.blz" "$P/a.c"
says "the working directory's std/ answered for a BLITZ_HOME that holds none" "E_PRELUDE_MISSING"

# ── lib/ is the same tree's ──────────────────────────────────────────────────
mkdir "$P/lib"; printf '#error "the lib/ of the project"\n' > "$P/lib/preamble.h"
printf 'fn one() -> i64\n    return 1\nend\n\nfn main()\n    println(one())\nend\n' > "$P/patch.blz"
printf 'fn one() -> i64\n    return 2\nend\n' > "$P/new.txt"
at "$P" - "$T/build/blitzc" graph dump patch.blz
H=$(python3 -c 'import json, sys; print([d["hash"] for d in json.loads(sys.argv[1])["decls"] if d["id"] == "fn:one"][0])' "$OUT" 2>&1)
at "$P" - "$T/build/blitzc" graph patch patch.blz --op "replace fn:one expect=$H payload=new.txt"
takes "graph patch compiled the C against the project's folder lib/"
grep -q "return 2" "$P/patch.blz" || bad "the patch was not applied" "$OUT"

[ "$BAD" = 0 ] || { echo "$BAD wrong"; exit 1; }
echo "PASS: the library is the compiler's own, from any working directory"
