#!/usr/bin/env bash
# A run-time report names a std/ file by its module spelling (`std/string.blz`),
# never by the absolute path the compiler found it under: the report is read on
# other machines than the one that built the program, and the path leaks that
# machine's directory layout. Every site the emitted program can print, and
# every `#line` directive the C compiler and a stop's chain read, goes through
# CodeGen_file_label, so the check is over the WHOLE emitted C, not one stop
# kind: no line of the program may contain the std/ directory's absolute
# spelling, which also makes the C the same wherever the checkout lives. The
# std/ copy lives under a distinctive directory so a leak is unmistakable, and
# the stop is also run for its real stderr.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

HOMEDIR="$TMP/build_machine_layout/blitz_home"
mkdir -p "$HOMEDIR" "$TMP/work"
cp -r "$REPO/std" "$HOMEDIR/std"
cp -r "$REPO/lib" "$HOMEDIR/lib"
# The planted copy is told apart from the checkout's by where its lines fall:
# SHIFT blank lines ahead of std/string.blz move every site in it, so a stop
# naming the shifted line can only have come from the planted copy.
SHIFT=7
{ for _ in $(seq 1 "$SHIFT"); do echo; done; cat "$REPO/std/string.blz"; } > "$HOMEDIR/std/string.blz"
SITE=$(grep -n 's\.length \* n' "$REPO/std/string.blz" | head -1 | cut -d: -f1)
[ -n "$SITE" ] || fail "no 's.length * n' site in std/string.blz to stop at"
SITE=$((SITE + SHIFT))

cat > "$TMP/work/p.blz" <<'B'
fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    const n: i64 = 9223372036854775807
    println("ab".repeat(&a, n).length)
end
B

cd "$TMP/work" || fail "cannot cd"
BLITZ_HOME="$HOMEDIR" "$BLITZC" p.blz p.c > fe.log 2>&1 || { cat fe.log; fail "front end rejected the program"; }
gcc $BLZ_CSEM -I "$HOMEDIR/lib" p.c -o p -O0 -lm -w || fail "gcc rejected the program"

# Every site, run-time strings and `#line` directives alike: no line of the
# emitted C holds that directory.
if grep -F "$HOMEDIR" p.c > leak.txt; then
    head -3 leak.txt; fail "the emitted C names the build machine's std/ path"
fi
# The directives name the module by its spelling (and there are some).
grep -qF '"std/string.blz"' p.c || fail "no #line directive names std/string.blz"

./p > out.txt 2> err.txt; rc=$?
[ "$rc" -ne 0 ] || fail "the overflow did not stop the program"
# Non-vacuity: the stop names the SHIFTED line, so the compiler read std/
# from the planted directory, not from the checkout.
grep -qxF "overflow: s.length * n at std/string.blz:$SITE" err.txt \
    || { cat err.txt; fail "stop does not name the planted site std/string.blz:$SITE (std/ was not read from the planted directory, or the site is named another way)"; }
echo "PASS api_test_std_site_path.sh"
