#!/usr/bin/env bash
# What blitz.sh does with a compiler by its old name (#2178; blz_old_name): renames it where there is no build/blitzc,
# removes it where it is a rebuild's own leftover, and stops where it may be somebody's. The compilers are stubs that
# compile nothing, so `rebuild` ends right after it, and what is looked at is build/.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh), and doesn't use it.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
export BLITZ_HOME="$REPO"
S=$(mktemp -d "${TMPDIR:-/tmp}/blitz_old_name.XXXXXX")
trap 'rm -rf "$S"' EXIT
OLD=$(sed -n 's/^BLZ_OLD_NAME=//p' "$REPO/blitz.sh")
[ -n "$OLD" ] || { echo "FAIL: blitz.sh has no BLZ_OLD_NAME"; exit 1; }
fail() { echo "FAIL: $1"; echo "$OUT"; ls -A "$S/t/build"; exit 1; }

fresh() {   # a tree with an empty build/
    rm -rf "$S/t"; mkdir -p "$S/t/build"
    cp "$REPO/blitz.sh" "$S/t/"
    for d in lib std src tools; do ln -s "$REPO/$d" "$S/t/$d"; done
}
stub() { printf '#!/bin/sh\n# %s\nexit 3\n' "$2" > "$S/t/build/$1"; chmod +x "$S/t/build/$1"; }
runs() { OUT=$(cd "$S/t" && ./blitz.sh "$@" 2>&1) && RC=0 || RC=$?; }
has() { grep -q "# $2" "$S/t/build/$1" 2>/dev/null; }
none() { [ -z "$(find "$S/t/build" -name "$OLD*")" ]; }

fresh; stub "$OLD" one; stub "$OLD.checkpoint" two; echo "k 9" > "$S/t/build/$OLD.peak"
runs rebuild
{ has blitzc one && has blitzc.checkpoint two && [ -f "$S/t/build/blitzc.peak" ] && none; } || fail "an old checkout's compiler does not take the name"
grep -q "is build/blitzc now" <<< "$OUT" || fail "the renaming is not said"
grep -q "Self-compilation failed" <<< "$OUT" || fail "the rebuild does not go on with the renamed compiler"

fresh; stub blitzc new; stub "$OLD" one; stub "$OLD.checkpoint" one; stub "$OLD.prev" zero; touch -d '2 hours ago' "$S/t/build/$OLD"
runs rebuild
{ has blitzc new && none; } || fail "a rebuild's own leftover stays"
grep -q "Removed build/$OLD," <<< "$OUT" || fail "what was removed is not said"
! grep -q "is newer than" <<< "$OUT" || fail "an older leftover is called the newer one"

# Back from a branch of before, built there: the leftover is the newer one. build/blitzc stays, and is what compiles.
fresh; stub blitzc new; touch -d '2 hours ago' "$S/t/build/blitzc"; stub "$OLD" one; stub "$OLD.checkpoint" one
printf 'echo "asked the one that stays" >&2\n' | sed -i '1r /dev/stdin' "$S/t/build/blitzc"; touch -d '2 hours ago' "$S/t/build/blitzc"
runs rebuild
{ has blitzc new && none; } || fail "the wrong one stays after a build on an old branch"
grep -q "is newer than build/blitzc" <<< "$OUT" || fail "that the newer one was removed is not said"
grep -q "asked the one that stays" <<< "$OUT" || fail "the rebuild does not compile with the one that stays"

# Two commands at once in one tree: whole, the second one comes in between any two steps of the first. Neither
# fails, and nothing is left half renamed or half removed. (The second one leaves nothing to do, so a run asks one
# step only, and the first <skip> steps are let pass.)
cat > "$S/two.sh" <<'TWO'
set -euo pipefail
BUILD_DIR=$1 skip=$2 n=0
other() {
    n=$((n + 1))
    [ "$n" -gt "$skip" ] && [ -z "${SECOND:-}" ] || return 0
    SECOND=1 bash "$0" "$BUILD_DIR" 0 || { echo "the second one fails before: $*"; touch "$BUILD_DIR/bad"; }
}
mv() { other "mv $*"; command mv "$@"; }
rm() { other "rm $*"; command rm "$@"; }
cmp() { other "cmp $*"; command cmp "$@"; }
TWO
{ sed -n '/^BLZ_OLD_NAME=/,/^}/p' "$REPO/blitz.sh"; echo 'blz_old_name && [ -f "$BUILD_DIR/blitzc" ]'; } >> "$S/two.sh"
two() { OUT=$(bash "$S/two.sh" "$S/t/build" "$1" 2>&1) && [ ! -e "$S/t/build/bad" ]; }
for skip in 0 1 2 3 4 5 6 7; do
    rm -rf "$S/t/build"; mkdir "$S/t/build"
    stub "$OLD" one; stub "$OLD.checkpoint" two; stub "$OLD.prev" three; stub "$OLD.peak" four
    { two "$skip" && has blitzc one && has blitzc.checkpoint two && has blitzc.prev three && has blitzc.peak four && none; } \
        || fail "two at once, met at step $((skip + 1)), do not rename an old checkout's compiler"
    stub "$OLD" five; stub "$OLD.checkpoint" five; stub "$OLD.prev" six
    { two "$skip" && has blitzc one && none; } || fail "two at once, met at step $((skip + 1)), do not remove a leftover"
done

for command in rebuild recover "check --only=lint-tools"; do
    fresh; stub blitzc new; stub "$OLD" mine; stub "$OLD.checkpoint" one
    # shellcheck disable=SC2086
    runs $command
    [ "$RC" -ne 0 ] || fail "$command goes on beside a compiler that may be somebody's"
    grep -q "is beside build/blitzc" <<< "$OUT" || fail "$command does not say what is beside build/blitzc"
    { has blitzc new && has "$OLD" mine; } || fail "$command touches what it can't tell"
done

fresh; stub blitzc new
runs rebuild
{ has blitzc new && ! grep -q "$OLD" <<< "$OUT"; } || fail "a checkout with one compiler hears of the old name"
echo "OK: an old checkout's compiler takes its name, a leftover goes and is named, another's stays and stops the command, and two at once agree"
