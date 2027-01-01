#!/usr/bin/env bash
# `@extern(header: …, link: …)` (#35): a program binds a function of a C
# library that is not one the runtime links by default, and every way the
# program is built links it. The library is built here, so the test needs no
# system package: a static `libblzxcount.a` beside the program, found through
# LIBRARY_PATH, and a header next to the .blz file that declares the function.
#   1. `blz run` links the library the declaration names and the program runs;
#   2. `blz test` does too (the test binary is a second link site);
#   3. the emitted C states the library once (`// blitz-link: blzxcount`), and
#      a program with no `@extern` states none — so no flag reaches gcc for it;
#   4. every function tools/cflags.sh defines reaches a `bash -c` child — the
#      shape of every parallel worker that links (the suite, contain_syscalls).
# EVIDENCE(arch-extern): a program binds a C library with @extern and every build of it links it
set -euo pipefail
BLITZC=$(realpath "$1")
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/blitz_extern_link.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
fail() { echo "FAIL: $1"; if [ $# -gt 1 ]; then echo "$2"; fi; exit 1; }

cat > "$WORK/count.c" <<'C'
#include <stdint.h>
int64_t blzx_twice(int64_t n) { return 2 * n; }
C
cat > "$WORK/count.h" <<'C'
#include <stdint.h>
int64_t blzx_twice(int64_t n);
C
gcc $BLZ_CSEM -c "$WORK/count.c" -o "$WORK/count.o"
ar rcs "$WORK/libblzxcount.a" "$WORK/count.o"

cat > "$WORK/main.blz" <<'B'
@extern(header: "count.h", link: "blzxcount")
fn blzx_twice(n: i64) -> i64 performs unsafe
end

fn main() performs unsafe
    println(blzx_twice(21))
end
B
cat > "$WORK/twice_test.blz" <<'B'
@extern(header: "count.h", link: "blzxcount")
fn blzx_twice(n: i64) -> i64 performs unsafe
end

test "the library links into the test binary" performs unsafe
    assertEq(blzx_twice(5), 10)?
end
B

cd "$WORK"
# EVIDENCE(cwrap-link): run, test and release link it, through LIBRARY_PATH
# EVIDENCE(cwrap-link-found): LIBRARY_PATH finds the library
OUT=$(LIBRARY_PATH="$WORK" "$REPO/blitz.sh" run main.blz 2>&1) || fail "blz run did not build or run the program" "$OUT"
[ "$(tail -1 <<< "$OUT")" = "42" ] || fail "blz run printed the wrong value" "$OUT"
OUT=$(LIBRARY_PATH="$WORK" "$REPO/blitz.sh" run main.blz --release 2>&1) || fail "a release build did not link the library" "$OUT"
[ "$(tail -1 <<< "$OUT")" = "42" ] || fail "the release build printed the wrong value" "$OUT"
# The emitted C is read from a file of this test's own: build/ is shared by
# every test the suite runs in parallel.
BLITZ_HOME="$REPO" "$BLITZC" run main.blz "$WORK/main.c" > /dev/null 2>&1 || fail "the compiler rejected main.blz"
[ "$(grep -cx '// blitz-link: blzxcount' "$WORK/main.c")" = "1" ] \
    || fail "the emitted C does not state the library exactly once"

OUT=$(LIBRARY_PATH="$WORK" "$REPO/blitz.sh" test twice_test.blz 2>&1) || fail "blz test did not link the library" "$OUT"
grep -q '1 passed' <<< "$OUT" || fail "blz test did not pass the test" "$OUT"

printf 'fn main()\n    println(1)\nend\n' > plain.blz
BLITZ_HOME="$REPO" "$BLITZC" run plain.blz "$WORK/plain.c" > /dev/null 2>&1 || fail "the compiler rejected plain.blz"
[ -z "$(blz_extern_libs "$WORK/plain.c")" ] || fail "a program with no @extern asked for a library"

# A clean environment: this shell sourced cflags.sh, so its exports would
# already be in the "before" list.
CFLAGS_FNS=$(env -i PATH="$PATH" bash --norc -c 'before=$(declare -F | cut -d" " -f3); . "$1"; declare -F | cut -d" " -f3 | grep -vxF "$before"' _ "$REPO/tools/cflags.sh")
[ -n "$CFLAGS_FNS" ] || fail "tools/cflags.sh defines no function — this check would be vacuous"
for fn in $CFLAGS_FNS; do
    bash -c "declare -F $fn > /dev/null" || fail "tools/cflags.sh's '$fn' does not reach a bash -c child: export it (export -f $fn)"
done
[ "$(bash -c 'blz_extern_libs "$1"' _ "$WORK/main.c")" = "-lblzxcount " ] \
    || fail "a bash -c child does not get the library flags of a program that names one"

echo "OK: blz run and blz test link the library an @extern names; a program with none links nothing extra"
