#!/usr/bin/env bash
# A program may be called what a file may be called. Its name goes into the C (`#line`), into the
# names of what the C compiler and the linker write (clang and lld put a random digit for each `%`
# of a temporary file's path), and stands beside the build's own files. Each of these names is run
# by both launchers, from one unit and from several, and a stop names the file as it is.
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="${1:-$REPO/build/blitzc}"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
mkdir "$TMP/p" "$TMP/p/plain??" "$TMP/a%b"
for f in "$REPO"/*; do ln -s "$f" "$TMP/a%b/${f##*/}"; done
cd "$TMP/p"
# One that would begin a line of the C, and include a file there.
line=$'x"\n%:include "nope.h"\n#line 1 "y.blz'
names=('100%.blz' 'a"b\c.blz' $'n\nl.blz' $'cr\r.blz' 'é.blz' 'plain??/.blz' program.blz tools.blz "$line")
[ ! -d "$TMP/a%b/build" ] || rm "$TMP/a%b/build"
mkdir "$TMP/a%b/build"
cp "$BLITZC" "$TMP/a%b/build/blitzc"
[ ! -e "$REPO/build/blz_run" ] || cp "$REPO/build/blz_run" "$TMP/a%b/build/"
unset "${!BLITZ_@}"
export BLITZ_UNIT_CACHE="$TMP/cache" TMPDIR="$TMP"
runs() {  # runs <home> <launcher> <units> <file>
    local out rc=0
    out=$(BLITZ_RUN="$2" BLITZ_UNITS="$3" "$1/blitz.sh" run "$4" 2> "$TMP/err") || rc=$?
    [ "$out" = hi ] && [ "$rc" -ne 0 ] || { head -5 "$TMP/err" >&2; fail "$(printf %q "$4") in ${1##*/} by $2, units $3: status $rc, stdout '$out'"; }
    [[ "$(< "$TMP/err")" == *"at $4:7"* ]] || { cat "$TMP/err" >&2; fail "$(printf %q "$4") by $2, units $3: the stop does not name the file"; }
}
launchers=(shell); [[ "$OSTYPE" != linux* ]] || [ ! -x "$REPO/build/blz_run" ] || launchers+=(driver)
for f in "${names[@]}"; do
    printf 'fn f(n: i64) -> i64\n    require n > 1\n    return n\nend\nfn main()\n    println("hi")\n    println(f(0))\nend\n' > "$f"
    for l in "${launchers[@]}"; do for u in 0 1; do runs "$TMP/a%b" "$l" "$u" "$f"; done; done
done
left=$(find "$TMP/a%b/build/programs" -name '.[0-9]*')
[ -z "$left" ] || fail "left behind: $left"
echo "a program is called what its file is: ${#names[@]} names by ${#launchers[@]} launchers, in a checkout with a % in its path"
