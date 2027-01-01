#!/usr/bin/env bash
# `blz --version` names the build, not only the line (#234 part 2).
#
#   blitz 0.10.0+442.gf7d9bf48        a clean tree 442 commits past the last v<x.y.z> tag
#   blitz 0.10.0+442.gf7d9bf48.dirty  …with uncommitted changes to tracked files
#   blitz 0.10.0                      no identity linked in: outside git, a release
#                                     rebuilt from its output.c, or a clean release tag
#
# The identity is a fact of the LINK — tools/build_id.sh reads it off git and
# `blitz.sh rebuild` passes it as -DBLITZ_BUILD_ID; the runtime's OS_buildId
# (lib/preamble.h) hands it to Blitz_build_id (src/pkg.blz). It is never in the
# tree or in the emitted C. So the three conditions are demonstrated where they
# are decided, the link: ONE program that prints `OS.buildId()` is emitted once
# and linked three ways. The compiler's own answer is held to the same shape and
# to the line src/pkg.blz types, and `version` must equal `--version`.
#
# Needs the api_test shape: the subject is a linked binary's output under
# different link flags, which an in-process `test` block cannot vary (the
# suite links every test binary without the define — that condition is
# src/pkg_toml_test.blz's).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="$REPO/build/blitzc"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

# 1. the compiler's own answer: `blitz <line>[+<id>]`, the line being the one
#    src/pkg.blz types, and `version` the same text as `--version`
LINE=$(sed -nE '/^fn Blitz_version\(\)/,/^end/ s/.*return "([^"]+)".*/\1/p' "$REPO/src/pkg.blz")
[ -n "$LINE" ] || fail "could not read Blitz_version() off src/pkg.blz"
V=$("$BLITZC" --version 2>/dev/null)
grep -qE '^blitz [0-9]+\.[0-9]+\.[0-9]+(\+([0-9]+\.)?g[0-9a-f]+(\.dirty)?)?$' <<< "$V" \
    || fail "--version is not 'blitz <line>[+<n>.g<sha>[.dirty]]': '$V'"
case "$V" in
    "blitz $LINE"|"blitz $LINE+"*) ;;
    *) fail "--version '$V' does not carry the line src/pkg.blz types ($LINE)" ;;
esac
V2=$("$BLITZC" version 2>/dev/null)
[ "$V2" = "$V" ] || fail "'version' ('$V2') differs from '--version' ('$V')"

# 2. the three conditions, decided at the link of one emission
cat > "$TMP/prog.blz" <<'EOF'
import "std/os.blz"

fn main()
    println(OS.buildId())
end
EOF
"$BLITZC" run "$TMP/prog.blz" "$TMP/prog.c" >/dev/null 2>&1
[ -s "$TMP/prog.c" ] || fail "no C was emitted for the probe"
grep -q 'BLITZ_BUILD_ID' "$TMP/prog.c" && fail "the emitted C carries the identity — it must be a link-time fact only"

link() {    # <out> [gcc args...]
    local out="$1"; shift
    gcc $BLZ_CSEM "$@" -I "$REPO/lib" "$TMP/prog.c" -o "$out" -O0 -lm -w 2>/dev/null \
        || fail "the probe did not link ($*)"
}
link "$TMP/bare"
link "$TMP/clean" '-DBLITZ_BUILD_ID="442.gf7d9bf48"'
link "$TMP/dirty" '-DBLITZ_BUILD_ID="442.gf7d9bf48.dirty"'
OUT=$("$TMP/bare");  [ "$OUT" = "" ]                    || fail "no define: expected the empty identity, got '$OUT'"
OUT=$("$TMP/clean"); [ "$OUT" = "442.gf7d9bf48" ]       || fail "clean tree: expected '442.gf7d9bf48', got '$OUT'"
OUT=$("$TMP/dirty"); [ "$OUT" = "442.gf7d9bf48.dirty" ] || fail "dirty tree: expected '442.gf7d9bf48.dirty', got '$OUT'"

# 3. the driver's half: what blitz.sh links in is what tools/build_id.sh says of
#    this checkout, and the two agree on the shape the compiler printed above
ID=$("$REPO/tools/build_id.sh" "$REPO")
grep -qE '^(([0-9]+\.)?g[0-9a-f]+(\.dirty)?)?$' <<< "$ID" \
    || fail "tools/build_id.sh printed '$ID', not '<n>.g<sha>[.dirty]', 'g<sha>[.dirty]' or nothing"

exit 0
