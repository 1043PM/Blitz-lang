#!/usr/bin/env bash
# What an import names is asked of the file that it stands in: one project, from
# any working directory and by any spelling of the file, and in it a package
# that the manifest declares, before any folder of the same name (#2278).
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
# Three folders `foo` that are no package, one of them another project's.
for d in "$P/foo" "$P/src/foo" "$O/foo" "$TMP/plain/foo"; do file "$d/a.blz" folder; done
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

manifest app 'foo = "1.0.0"' > "$P/blitz.toml"; locked foo > "$P/blitz.lock"
every "a folder stood in for the locked package" package
every "a path with a dot isn't the file's own" folder ./foo/a

# A name that the lock alone has says nothing about this file: its own folder is its own, and with none it is N005.
manifest app > "$P/blitz.toml"
every "a dependency's dependency took the file's own folder" folder
rm "$P/foo/a.blz" "$P/src/foo/a.blz"
refused "a phantom dependency" N005
for d in "$P/foo" "$P/src/foo"; do file "$d/a.blz" folder; done

# What stops a declared package isn't passed over for a folder, and the message gives the folder's line.
manifest app 'foo = "1.0.0"' > "$P/blitz.toml"; rm "$P/blitz.lock"
refused "a package that isn't installed" "N003"
refused "a package that isn't installed" '(The file beside this one is `import "./foo/a.blz"`.)'
locked foo > "$P/blitz.lock"; mv "$P/.blitz/pkg/foo-1.0.0" "$TMP/kept"
refused "a package that is gone from the cache" "N004"

# The package's folder may be a link: what it imports is asked of the project that installed it.
manifest foo 'bar = "1.0.0"' > "$TMP/kept/blitz.toml"; locked foo bar > "$P/blitz.lock"
file "$P/.blitz/pkg/bar-1.0.0/b.blz" bar; file "$TMP/kept/in/bar/b.blz" folder
printf 'import "in/x.blz"\n\npub fn from_package() -> i64\n    return x()\nend\n' > "$TMP/kept/a.blz"
printf 'import "../y.blz"\n\npub fn x() -> i64\n    return y()\nend\n' > "$TMP/kept/in/x.blz"
printf 'import "bar/b.blz"\n\npub fn y() -> i64\n    return from_bar()\nend\n' > "$TMP/kept/y.blz"
ln -s "$TMP/kept" "$P/.blitz/pkg/foo-1.0.0"
every "a package whose folder is a link" package

# A folder that the manifest names is the package as well.
file "$TMP/lib/a.blz" package; manifest foo > "$TMP/lib/blitz.toml"
manifest app '' '[deps.paths]' 'foo = "../lib"' > "$P/blitz.toml"
every "a folder stood in for a path dependency" package

# The manifest says the language line too.
manifest app | sed 's/0\.13/0.99/' > "$P/blitz.toml"
refused "the project's line" E_PRELUDE_LINE

[ "$BAD" = 0 ] || { echo "$BAD rows failed"; exit 1; }
echo "OK: ${#MAIN[@]} spellings of one file and ${#SRC[@]} of another, each in the same project, with the same packages"
