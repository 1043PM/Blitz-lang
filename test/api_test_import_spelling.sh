#!/usr/bin/env bash
# What an import names is asked of the file that it stands in, by any spelling of
# that file and from any working directory: its own folder, then the package that
# its project's manifest declares. Where both have the file the line is refused,
# except in an installed package, whose folder answers (#2278).
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_import_spelling.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
export BLITZ_HOME="$REPO"
BAD=0
bad() { BAD=$((BAD + 1)); echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2" | cut -c1-400 | sed -n 1,6p; return 0; }

manifest() { printf '[package]\nname = "%s"\nversion = "1.0.0"\nblitz = "0.13"\n\n[deps]\n' "$1"; shift; if [ $# -gt 0 ]; then printf '%s\n' "$@"; fi; }
locked() { for n in "$@"; do printf '[%s]\nversion = "1.0.0"\nsha256 = "00"\nsource = "https://example.test/%s.tar.gz"\n\n' "$n" "$n"; done; printf '[end]\n'; }
# file <path> <mark>: a module whose C has the mark in it.
file() { mkdir -p "$(dirname "$1")"; printf 'pub fn from_%s() -> i64\n    return 1\nend\n' "$2" > "$1"; }

P="$TMP/p"; O="$TMP/other"; mkdir -p "$P/src" "$P/sub" "$O" "$TMP/plain/deep"
# Folders `foo` that are no package, one of them another project's.
for d in "$P/foo" "$P/src/foo" "$O/foo"; do file "$d/a.blz" folder; done
file "$P/.blitz/pkg/foo-1.0.0/a.blz" package
manifest foo > "$P/.blitz/pkg/foo-1.0.0/blitz.toml"
manifest other > "$O/blitz.toml"
manifest sub > "$P/sub/blitz.toml"
ln -s p "$TMP/linked"; ln -s "$P" "$TMP/plain/deep/far"; ln -s "$P/src" "$TMP/plain/src"
printf '%s\n' 'import "foo/a.blz"' '' 'fn main()' '    println(from_NAME())' 'end' > "$TMP/form"

# Each way to spell p/main.blz and p/src/main.blz: the working directory and the path.
MAIN=("$P main.blz" "$P ./main.blz" "$P src/../main.blz" "$P sub/../main.blz" "$P $P/main.blz" "$P/src ../main.blz" "$P/sub ../main.blz"
      "$O ../p/main.blz" "$O $P/main.blz" "$O ../linked/main.blz" "$TMP p/main.blz" "$TMP linked/main.blz" "$TMP/linked main.blz"
      "$TMP/plain deep/far/main.blz" "$TMP/plain $TMP/linked/main.blz" "$P/foo ../main.blz" "/ ${P#/}/main.blz")
SRC=("$P src/main.blz" "$P ./src/main.blz" "$P/src main.blz" "$P/src ./main.blz" "$P/src $P/src/main.blz" "$P/sub ../src/main.blz"
     "$O ../p/src/main.blz" "$O ../p/sub/../src/main.blz" "$TMP linked/src/main.blz" "$TMP/plain src/main.blz" "$TMP/plain/src main.blz"
     "$TMP/plain/deep far/src/main.blz" "$P/src/foo ../main.blz")
way() { OUT=$(cd "${1%% *}" && timeout 60 "$BLITZC" run "${1#* }" "$TMP/w.c" 2>&1); RC=$?; }
# every <what> <package|folder>: each spelling compiles, with that module. (The other one has no function of the name.)
every() {
    for f in "$P/main.blz" "$P/src/main.blz"; do sed "s/NAME/$2/; s#foo/a#${3:-foo/a}#" "$TMP/form" > "$f"; done
    for w in "${MAIN[@]}" "${SRC[@]}"; do way "$w"; [ "$RC" = 0 ] || bad "$1: ${w/ /, }" "$OUT"; done
}
# refused <what> <text>: each spelling is refused with the text.
refused() {
    for w in "${MAIN[@]}" "${SRC[@]}"; do way "$w"; if [ "$RC" = 0 ] || ! grep -qF -- "$2" <<< "$OUT"; then bad "$1: ${w/ /, }" "$OUT"; fi; done
}

TWO="E_IMPORT_TWO_FILES: \`foo/a.blz\` is a file of the package \`foo\`"
# (The empty folder that stays is a working directory of the spellings.)
apart() { for d in "$P/foo" "$P/src/foo"; do mv "$d" "$d.away"; mkdir "$d"; done; }
together() { for d in "$P/foo" "$P/src/foo"; do rm -r "$d"; mv "$d.away" "$d"; done; }

# Both have the file: refused, and each of the two fixes that the message gives is that file.
manifest app 'foo = "1.0.0"' > "$P/blitz.toml"; locked foo > "$P/blitz.lock"
every "the line before the two files" folder ./foo/a
for f in "$P/main.blz" "$P/src/main.blz"; do sed 's/NAME/folder/' "$TMP/form" > "$f"; done
refused "a folder and a package have the file" "$TWO"
refused "the refusal names the package's file" '.blitz/pkg/foo-1.0.0/a.blz`, and there is'
refused "the refusal gives no line for the folder's file" 'For the one beside this file write `import "./foo/a.blz"`; for the package'"'"'s, give the folder `foo` beside this file another name.'
apart; every "the package's file, its folder's name given to no other" package; together
# A path in another language's form is answered with the same words.
for f in "$P/main.blz" "$P/src/main.blz"; do sed 's/NAME/folder/; s#foo/a\.blz#foo.a#' "$TMP/form" > "$f"; done
refused 'the path `foo.a` names two files' "\`foo/a.blz\` is a file of the package \`foo\`"

# The folder alone has it: it isn't in the package, or the package isn't there.
mv "$P/.blitz/pkg/foo-1.0.0/a.blz" "$TMP/a.kept"
every "a file that only the folder has" folder
apart; refused "a file that neither has" N004; together
mv "$TMP/a.kept" "$P/.blitz/pkg/foo-1.0.0/a.blz"
mv "$P/blitz.lock" "$TMP/lock"
every "a folder beside a package that isn't installed" folder
apart; refused "a package that isn't installed" N003; together
mv "$TMP/lock" "$P/blitz.lock"

# One file on disk isn't two: the folder's is a link to the package's.
apart; for d in "$P/foo" "$P/src/foo"; do ln -s "$P/.blitz/pkg/foo-1.0.0/a.blz" "$d/a.blz"; done
every "a link to the package's file" package
together

# A name that the lock alone has says nothing about this file: its own folder is its own, and with none it is N005.
manifest app > "$P/blitz.toml"
every "a dependency's dependency took the file's own folder" folder
apart; refused "a phantom dependency" N005; together

# A path dependency is a package like the others.
file "$TMP/lib/a.blz" package; manifest foo > "$TMP/lib/blitz.toml"
manifest app '' '[deps.paths]' 'foo = "../lib"' > "$P/blitz.toml"
refused "a folder and a path dependency have the file" "$TWO"
apart; every "a path dependency" package; together
mv "$TMP/lib/a.blz" "$TMP/a.kept"; every "a file that the path dependency hasn't" folder; mv "$TMP/a.kept" "$TMP/lib/a.blz"
# ... also where it is the folder itself.
mv "$P/src/foo/a.blz" "$TMP/a.kept"; ln -s ../../foo/a.blz "$P/src/foo/a.blz"
manifest app '' '[deps.paths]' 'foo = "foo"' > "$P/blitz.toml"
every "the path dependency is the folder" folder
rm "$P/src/foo/a.blz"; mv "$TMP/a.kept" "$P/src/foo/a.blz"

# In an installed package the folder answers, for nobody can mend it there; its folder may be a link.
apart; manifest app 'foo = "1.0.0"' > "$P/blitz.toml"; locked foo bar > "$P/blitz.lock"
AT="$P/.blitz/pkg/foo-1.0.0"; manifest foo 'bar = "1.0.0"' > "$AT/blitz.toml"
bar() { printf 'pub fn whose_bar() -> i64\n    return 1\nend\n\npub fn from_%s() -> i64\n    return 1\nend\n' "$2" > "$1"; }
# (The file that imports it is reached through a `..`: where the folder is a link, its project is still the one that
# installed it, and not the one that the link leads to.)
mkdir -p "$AT/in"; printf 'import "in/x.blz"\n\npub fn from_package() -> i64\n    return x()\nend\n' > "$AT/a.blz"
printf 'import "../y.blz"\n\npub fn x() -> i64\n    return y()\nend\n' > "$AT/in/x.blz"
mkdir -p "$P/.blitz/pkg/bar-1.0.0" "$AT/bar"; bar "$P/.blitz/pkg/bar-1.0.0/b.blz" dependency; bar "$AT/bar/b.blz" own
for round in folder link; do
    for has in both own dependency; do
        whose=own; [ "$has" != dependency ] || whose=dependency
        printf 'import "bar/b.blz"\n\npub fn y() -> i64\n    return from_%s()\nend\n' "$whose" > "$AT/y.blz"
        [ "$has" != own ] || mv "$P/.blitz/pkg/bar-1.0.0/b.blz" "$TMP/b.kept"
        [ "$has" != dependency ] || mv "$AT/bar/b.blz" "$TMP/b.kept"
        every "in an installed package (a $round) $has has the file" package
        [ "$has" != own ] || mv "$TMP/b.kept" "$P/.blitz/pkg/bar-1.0.0/b.blz"
        [ "$has" != dependency ] || mv "$TMP/b.kept" "$AT/bar/b.blz"
    done
    [ "$round" = link ] || { mv "$AT" "$TMP/kept"; ln -s "$TMP/kept" "$AT"; }
done
together

# Up to 0.13.2 a folder of the working directory went before the package where the manifest lay above it. Where that
# one has another file the line is refused, and each way out is that file.
Q="$TMP/q"; file "$Q/.blitz/pkg/foo-1.0.0/a.blz" package; manifest foo > "$Q/.blitz/pkg/foo-1.0.0/blitz.toml"
file "$TMP/qlib/a.blz" package; manifest foo > "$TMP/qlib/blitz.toml"; file "$Q/src/foo/a.blz" folder; file "$Q/src/x/foo/a.blz" folder
locked foo > "$Q/blitz.lock"; mkdir -p "$Q/src/h" "$Q/sub"; manifest sub > "$Q/sub/blitz.toml"
inner() { printf 'import "%s"\n\npub fn h() -> i64\n    return from_%s()\nend\n' "$1" "$2" > "$Q/src/h/h.blz"; sed "s/NAME/$2/; s#foo/a.blz#$1#" "$TMP/form" > "$Q/m.blz"; cp "$Q/m.blz" "$Q/src/h/main.blz"; }
printf 'import "h/h.blz"\n\nfn main()\n    println(h())\nend\n' > "$Q/src/m.blz"
for how in 'foo = "1.0.0"' '[deps.paths]'; do
    manifest app "$how" > "$Q/blitz.toml"; [ "$how" != '[deps.paths]' ] || echo 'foo = "../qlib"' >> "$Q/blitz.toml"
    # the working directory, the path, and the folder's line from the file with the import
    for w in "$Q/src m.blz ../foo/a.blz" "$Q/src ./m.blz ../foo/a.blz" "$Q/src h/main.blz ../foo/a.blz" "$Q/src h/../m.blz ../foo/a.blz" "$Q/src/x ../m.blz ../x/foo/a.blz" "$Q/src/x ../h/main.blz ../x/foo/a.blz"; do
        line="${w##* }"; w="${w% *}"
        inner foo/a.blz package; way "$w"
        if [ "$RC" = 0 ] || ! grep -qF "E_IMPORT_TWO_FILES: \`foo/a.blz\` is a file of the package" <<< "$OUT" || ! grep -qF "write \`import \"$line\"\`" <<< "$OUT"; then bad "a folder that was read before the package ($how): ${w/ /, }" "$OUT"; fi
        inner "$line" folder; way "$w"; [ "$RC" = 0 ] || bad "its line $line: ${w/ /, }" "$OUT"
        inner foo/a.blz package; mv "${w%% *}/foo" "${w%% *}/other"
        way "$w"; [ "$RC" = 0 ] || bad "the package's, with that folder's name changed: ${w/ /, }" "$OUT"
        mv "${w%% *}/other" "${w%% *}/foo"
    done
    # From the manifest's folder the package always went first, and two folders with no package stay as they were.
    file "$Q/foo/a.blz" folder; inner foo/a.blz package; way "$Q src/m.blz"; [ "$RC" = 0 ] || bad "from the project's folder" "$OUT"
    rm -r "$Q/foo"
done
manifest app > "$Q/blitz.toml"; rm "$Q/blitz.lock"; inner foo/a.blz folder
way "$Q/src m.blz"; [ "$RC" = 0 ] || bad "a folder of the working directory, and no package" "$OUT"
# A project in a project, each with its lock: by its bare name the inner one's was read.
file "$Q/sub/.blitz/pkg/foo-2.0.0/a.blz" inner; manifest sub 'foo = "1.0.0"' > "$Q/sub/blitz.toml"; locked foo > "$Q/blitz.lock"
locked foo | sed 's/1\.0\.0/2.0.0/' > "$Q/sub/blitz.lock"; sed 's/NAME/package/' "$TMP/form" > "$Q/sub/m.blz"
way "$Q/sub m.blz"; grep -qF 'is a file of two projects here' <<< "$OUT" || bad "a project in a project" "$OUT"
for w in "$Q/sub $Q/sub/m.blz" "$Q sub/m.blz"; do way "$w"; [ "$RC" = 0 ] || bad "a project in a project: ${w/ /, }" "$OUT"; done

# What neither the file's folder nor a package has is looked for in the working directory, as it always was: the one
# place that goes by where the compiler runs, so another project's folder gives its own file there.
manifest app > "$P/blitz.toml"; file "$P/util/u.blz" here; file "$O/util/u.blz" there
sed 's/NAME/here/; s#foo/a#util/u#' "$TMP/form" > "$P/src/main.blz"
way "$P src/main.blz"; [ "$RC" = 0 ] || bad "a file under the working directory isn't found" "$OUT"
way "$O ../p/src/main.blz"; grep -q from_here <<< "$OUT" || bad "another project's working directory has no say any more: say so in IDIOMS, SYNTAX and FEATURES" "$OUT"

# The manifest says the language line too.
manifest app | sed 's/0\.13/0.99/' > "$P/blitz.toml"
refused "the project's line" E_PRELUDE_LINE

[ "$BAD" = 0 ] || { echo "$BAD rows failed"; exit 1; }
echo "OK: ${#MAIN[@]} spellings of one file and ${#SRC[@]} of another, each in the same project, with the same packages"
