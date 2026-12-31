#!/usr/bin/env bash
# The compiler has shorter ways to the same answer: it reads of std/ what a program reaches, and leaves bodies unread.
# It leaves such a way where a variable asks it to print or to judge a whole compile. The suite's runner sets two
# variables of its own, and while the compiler took them for such, every test was compiled the long way and the suite was green.
#
# So the runner fails where a native test was compiled another way than `blz run` compiles it (blz_ways_count). A small
# tree with this one's compiler: three tests, by the shell and by build/blz_run, with what `blz check` sets; then the
# same with a variable that asks for the long way, each that there is, and with a part that lacks a row, so that each
# compile starts over with everything; then with a share by part that isn't reached, and with no test at all.
# And first of all, one compile in the environment that an api test is given.
set -euo pipefail
BLITZC="$(cd -- "$(dirname -- "$1")" && pwd)/$(basename -- "$1")"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
H="$(mktemp -d "${TMPDIR:-/tmp}/blitz_suite_ways.XXXXXX")"
trap 'rm -rf "$H"' EXIT
fail() { echo "FAIL: $1"; echo "${2:-}" | tail -n 25; exit 1; }
LAUNCHERS="shell"
if [ "$(uname -s)" = "Linux" ]; then "$REPO/tools/run/make.sh"; LAUNCHERS="shell driver"; fi
printf 'fn main()\n    println(1)\nend\n' > "$H/one.blz"
(cd "$REPO" && BLITZ_WAYS_LOG="$H/one" BLITZ_HOME="$REPO" "$BLITZC" run "$H/one.blz" "$H/one.c") > "$H/said" 2>&1 || fail "a program of one line isn't compiled" "$(cat "$H/said")"
[ "$(cat "$H/one")" = "part"$'\t\n'"left"$'\t' ] || fail "an api test's compile takes another way than \`blz run\`: a variable that the suite sets asks for it" "$(cat "$H/one"; compgen -e | grep '^BLITZ_')"
for d in lib std tools bin src; do ln -s "$REPO/$d" "$H/$d"; done
cp "$REPO/blitz.sh" "$H/"
mkdir -p "$H/build" "$H/test"
ln -s "$BLITZC" "$H/build/blitzc"
[ ! -e "$REPO/build/blz_run" ] || ln -s "$REPO/build/blz_run" "$H/build/blz_run"
for t in a b c; do printf 'test "%s"\n    println("%s")\nend\n' $t $t > "$H/test/test_$t.blz"; done
printf 'test_%s.blz\n' a b c > "$H/only"
# What the suite this runs in was asked for is not asked of these.
unset BLITZ_RUN BLITZ_UNITS BLITZ_UNITS_LOG BLITZ_CC BLZ_EDIT_CC BLITZ_WAYS_LOG
export BLITZ_HOME="$H" BLITZ_TEST_ONLY="$H/only" BLITZ_TEST_JOBS=1
suite() { RC=0; OUT="$(cd "$H" && env "$@" bash blitz.sh test 2>&1)" || RC=$?; LAST="$(tail -n 1 <<< "$OUT")"; }

for r in $LAUNCHERS; do
    suite BLITZ_RUN=$r BLITZ_VERIFY_STRICT=1 BLITZ_DIAG_LOG="$H/diag"
    [ "$RC" -eq 0 ] && grep -q "with a part of std/ read: 3 of 3\." <<< "$LAST" || fail "$r: three tests by part, status $RC" "$OUT"
    suite BLITZ_RUN=$r BLITZ_STD_DECLS=all
    [ "$RC" -eq 1 ] && grep -q "test_b.blz: whole switch, left" <<< "$OUT" || fail "$r: a variable that has std/ read whole, status $RC, want 1 and each test" "$OUT"
    for how in "lose:println part , left again names" "whole whole switch, left"; do
        suite BLITZ_RUN=$r BLITZ_STD_DECLS=${how%% *}
        [ "$RC" -eq 1 ] && grep -qF "test_b.blz: ${how#* }" <<< "$OUT" || fail "$r: BLITZ_STD_DECLS=${how%% *}, status $RC, want 1 and \`${how#* }\`" "$OUT"
    done
done
# A program that has everything read for what it is itself, as src/ says that of it (the words of StdReach_all), is no such test.
printf '@extern(header: "<stdlib.h>", symbol: "llabs")\nfn c_llabs(n: i64) -> i64 performs unsafe\nend\n\ntest "d"\n    println(c_llabs(-4))\nend\n' > "$H/test/test_d.blz"
echo test_d.blz >> "$H/only"
for r in $LAUNCHERS; do
    suite BLITZ_RUN=$r
    [ "$RC" -eq 0 ] && grep -q "with a part of std/ read: 3 of 4\." <<< "$LAST" || fail "$r: a test that binds a symbol has all of std/ read, status $RC, want 0" "$OUT"
done
rm "$H/test/test_d.blz"; printf 'test_%s.blz\n' a b c > "$H/only"
# A std/ that was edited since the compiler was built: every `blz run` reads it whole, and the suite says so and passes. The
# edited file is long, and what is said is why all was read, not that there was much of it.
rm "$H/std"; cp -r "$REPO/std" "$H/std"; echo "// a line more" >> "$H/std/string.blz"
for r in $LAUNCHERS; do
    suite BLITZ_RUN=$r
    [ "$RC" -eq 0 ] && grep -qF "is not the one that this compiler was built beside, so 3 read all of it" <<< "$LAST" || fail "$r: three tests beside a std/ that was edited, status $RC, want 0 and that it is said" "$OUT"
done
rm -r "$H/std"; ln -s "$REPO/std" "$H/std"
n=0
while read -r sw; do
    n=$((n + 1))
    suite "$sw=1"
    [ "$RC" -eq 1 ] || fail "$sw=1 has the tests compiled another way, and the suite passes" "$OUT"
done < <(sed -nE 's|^//   SWITCH (BLITZ_[A-Z_]+) +prints.*|\1|p' "$REPO/src/diag_ablate.blz"; echo BLITZ_STD_NAMED)
[ "$n" -ge 10 ] || fail "only $n variables of src/diag_ablate.blz print"

sed -i 's/^    BLZ_WAYS_PART=.*/    BLZ_WAYS_PART=101/' "$H/blitz.sh"
rm "$H/src"; mkdir "$H/src"     # (A whole suite: these three tests are all there is.)
suite -u BLITZ_TEST_ONLY
[ "$RC" -eq 1 ] && grep -q "Only 3 of the 3 native tests" <<< "$OUT" || fail "a share that isn't reached, status $RC, want 1" "$OUT"
rm "$H"/test/test_*.blz
suite -u BLITZ_TEST_ONLY
[ "$RC" -eq 1 ] && grep -q "Only 0 of the 0 native tests" <<< "$OUT" || fail "a suite of no tests, status $RC, want 1" "$OUT"
echo "a suite whose tests are compiled another way than \`blz run\` compiles them fails: $n variables that ask for it, by $LAUNCHERS"
