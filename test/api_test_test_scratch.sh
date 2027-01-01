#!/usr/bin/env bash
# A test run's scratch files are private to that run.
#
# Two checkouts running the suite at once ran the same test binaries at the same
# moment, and a test that wrote a fixed /tmp path read the other run's file. A
# test binary now makes a directory of its own under the TMPDIR it inherits and
# points TMPDIR at it before its first test; it removes the directory when it
# exits, and a test child that STOPS (which exits too) must not remove it for
# the tests after it.
#
# Needs the api_test shape: what is asserted is the environment a test binary
# gives its tests and what it leaves behind after it exits, which no test block
# can see from inside.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_test_scratch.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$REPO" || fail "cannot cd to the repo"

cat > "$TMP/scratch.blz" <<'EOF'
import "std/os.blz"

// R73 D1: the tests write under TMPDIR, which the harness names at run
// time — no grant can name it, so the width is the whole filesystem, said here.
allow env, fs path("**")

fn scratch(arena: *Arena, name: string) -> string performs env
    const dir: string = OS.getenv(arena, "TMPDIR")
    return f"{dir}/{name}"
end

test "the scratch directory is the run's own" performs env, fs
    const dir: string = OS.getenv(ambient, "TMPDIR")
    println(f"DIR={dir}")
    assertTrue(File.isDir(ambient, dir)?)?
    File.write(scratch(ambient, "kept.txt"), "kept")?
end

test "a stop in one test" stops "overflow"
    const big: i64 = 9223372036854775807
    println(big + 1)
end

test "does not remove the directory for the next" performs env, fs
    assertTrue(File.exists(ambient, scratch(ambient, "kept.txt"))?)?
end
EOF

"$BLITZC" "$TMP/scratch.blz" "$TMP/scratch.c" > "$TMP/fe.log" 2>&1 || { cat "$TMP/fe.log"; fail "front end rejected the scratch tests"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/scratch.c" -o "$TMP/scratch" -O0 -lm -w || fail "gcc rejected the scratch tests"

OUTER="$TMP/outer"
mkdir -p "$OUTER"
run() { TMPDIR="$OUTER" "$TMP/scratch" 2>&1; }

OUT1=$(run); RC=$?
[ "$RC" -eq 0 ] || fail "the scratch tests failed (exit $RC)
$OUT1"
D1=$(sed -n 's/.*DIR=//p' <<< "$OUT1")
[ -n "$D1" ] || fail "no DIR= line in the output
$OUT1"
[ "$D1" != "$OUTER" ] || fail "the tests saw the inherited TMPDIR itself, not a directory of their own"
case "$D1" in
    "$OUTER"/blitz-test.*) ;;
    *) fail "the run's directory '$D1' is not made under the inherited TMPDIR '$OUTER'" ;;
esac
[ ! -e "$D1" ] || fail "the run's directory '$D1' outlived the run"
[ -z "$(ls -A "$OUTER")" ] || fail "the run left something in the inherited TMPDIR: $(ls -A "$OUTER")"

# A second run gets a different directory — the property two concurrent runs need.
OUT2=$(run); RC=$?
[ "$RC" -eq 0 ] || fail "the second run failed (exit $RC)
$OUT2"
D2=$(sed -n 's/.*DIR=//p' <<< "$OUT2")
[ "$D1" != "$D2" ] || fail "two runs were given the same scratch directory '$D1'"

echo "PASS api_test_test_scratch.sh"
