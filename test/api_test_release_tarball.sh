#!/usr/bin/env bash
# What a release publishes runs a program where it is unpacked, with nothing else of Blitz there.
#
# tools/release_tarball.sh makes the tarball the Release workflow makes; it is unpacked in an empty folder,
# and its own `bin/blz` runs in another, with an empty environment: a program, the same with --release, a test
# file, a verification, and a package whose manifest names this line of the language. Who installs a tarball
# has no checkout to build from, so what `blz run` runs a program with has to be in it: it is, and without it
# `blz run` says so and does not go another way without a word.
set -euo pipefail
BLITZC=$(realpath "$1")
REPO=$(cd "$(dirname "$0")/.." && pwd)
export BLITZ_HOME="$REPO"
S=$(mktemp -d "${TMPDIR:-/tmp}/blitz_tarball.XXXXXX")
trap 'rm -rf "$S"' EXIT
fail() { echo "FAIL: $1"; if [ $# -gt 1 ]; then echo "$2"; fi; exit 1; }
. "$REPO/tools/unchecked.sh"
if [ "$(uname -s)" != "Linux" ]; then blz_not_here "api_test_release_tarball.sh" "Linux, and this is $(uname -s)"; fi

V=$("$BLITZC" --version | awk '{print $2}'); V="${V%%+*}"
[ -n "$V" ] || fail "no version read off $BLITZC --version"
mkdir "$S/out" "$S/at" "$S/work" "$S/home"
tarball=$("$REPO/tools/release_tarball.sh" "$V" linux-x86_64 "$BLITZC" "$S/out")
tar -xzf "$tarball" -C "$S/at"
H="$S/at/blitz-$V"
[ -x "$H/build/blz_run" ] || fail "the tarball has no build/blz_run"

# blz <arguments>: the unpacked one. Sets OUT and RC.
blz() { RC=0; OUT=$(cd "$S/work" && env -i PATH="/usr/bin:/bin" HOME="$S/home" TMPDIR="$S/work" "$H/bin/blz" "$@" 2>&1) || RC=$?; }
says() { [ "$RC" -eq "$1" ] && [ "$OUT" = "$2" ] || fail "$3: status $RC, and it printed" "$OUT"; }

printf 'fn main()\n    println("hello")\nend\n' > "$S/work/hello.blz"
blz run hello.blz; says 0 "hello" "blz run"
blz run hello.blz --release; says 0 "hello" "blz run --release"
printf 'fn main()\n    exit(3)\nend\n' > "$S/work/three.blz"
blz run three.blz; says 3 "" "a program's status"
printf 'test "adds"\n    assertEq(1 + 1, 2)?\nend\n' > "$S/work/t.blz"
blz test t.blz
[ "$RC" -eq 0 ] && grep -q "1 passed; 0 failed" <<< "$OUT" || fail "blz test: status $RC" "$OUT"
blz verify hello.blz
[ "$RC" -eq 0 ] || fail "blz verify: status $RC" "$OUT"

mkdir "$S/work/pkg"
printf '[package]\nname = "greets"\nversion = "0.1.0"\nblitz = "%s"\n' "${V%.*}" > "$S/work/pkg/blitz.toml"
printf 'fn main()\n    println("of the line")\nend\n' > "$S/work/pkg/main.blz"
blz run pkg/main.blz; says 0 "of the line" "a package of line ${V%.*}"

rm "$H/build/blz_run"
blz run hello.blz
[ "$RC" -eq 1 ] && grep -q "build/blz_run is missing: install the release again" <<< "$OUT" || fail "without build/blz_run: status $RC, want 1 and a line that names it" "$OUT"
blz test
[ "$RC" -eq 1 ] && [ "$(grep -c "build/blz_run is missing" <<< "$OUT")" -eq 1 ] && ! grep -q "Running Native" <<< "$OUT" \
    || fail "the suite without build/blz_run: status $RC, want 1 and one line, before any test" "$OUT"

echo "OK: an unpacked release runs, tests and verifies programs with nothing else there"
