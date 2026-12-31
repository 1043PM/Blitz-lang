#!/usr/bin/env bash
# build/blz_run (tools/run/), which `blz run` and `blz test` are on Linux, what blitz.sh is (BLITZ_RUN=shell) to whoever starts it.
#
# tools/run/same.py runs fifty command lines by it and by the shell's
# `run` and `test <file>`: an exit code, a stop with its chain, a crash, a program that blitzc refuses
# and one that the C compiler does, a trace in a file, --json and --release, a Ctrl-C
# that ends the program and one that the program handles. Status, stdout, stderr, the log
# and what is left in build/ have to be the same.
#
# What it may reuse is attacked nightly (tools/units_attack.py --blz-run,
# .github/workflows/nightly-units.yml).
set -euo pipefail
BLITZC="$(cd -- "$(dirname -- "$1")" && pwd)/$(basename -- "$1")"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/unchecked.sh"
if [ "$(uname -s)" != "Linux" ]; then blz_not_here "api_test_blz_run.sh" "Linux, and this is $(uname -s)"; fi
command -v clang > /dev/null 2>&1 || { echo "FAIL: clang is not installed: a program of several units is compiled with it"; exit 1; }
"$REPO/tools/run/make.sh"
BLITZC="$BLITZC" python3 "$REPO/tools/run/same.py"

# Without it, in a checkout that has a compiler: what is asked of it says so, once, and the shell's builds go on.
H="$(mktemp -d "${TMPDIR:-/tmp}/blitz_no_run.XXXXXX")"
trap 'rm -rf "$H"' EXIT
fail() { echo "FAIL: $1"; echo "${2:-}" | sed -n 1,20p; exit 1; }
for d in lib std tools bin src blitz.sh; do ln -s "$REPO/$d" "$H/$d"; done
mkdir -p "$H/build" "$H/test"
rm "$H/blitz.sh"; cp "$REPO/blitz.sh" "$H/"
printf 'fn main()\n    println("ran")\nend\n' > "$H/one.blz"
for t in a b c; do printf 'test "%s"\n    println("%s")\nend\n' $t $t > "$H/test/test_$t.blz"; done
printf 'test_%s.blz\n' a b c > "$H/only"
# (One at a time: more would compile the compiler, to know how much memory each may take.)
export BLITZ_UNIT_CACHE="$H/cache" BLITZ_HOME="$H" BLITZ_TEST_JOBS=1
unset BLITZ_RUN BLITZ_UNITS     # a suite may run by the other one, and from units
said() { grep -c "blz_run is missing" <<< "$OUT" || true; }
run() { RC=0; OUT="$(cd "$H" && env "$@" 2>&1)" || RC=$?; }

run bash blitz.sh units-runtime
[ "$RC" -eq 0 ] && [ -z "$OUT" ] || fail "a tree that is not built yet is no fault: status $RC" "$OUT"
ln -s "$BLITZC" "$H/build/blitzc"
run bash blitz.sh units-runtime
[ "$(said)" -eq 1 ] || fail "the runtime ahead, with a compiler and no build/blz_run, said it $(said) times" "$OUT"
run BLITZ_UNITS=1 bash blitz.sh run one.blz
[ "$RC" -eq 1 ] && [ "$(said)" -eq 1 ] || fail "a run said it $(said) times, status $RC" "$OUT"
run BLITZ_RUN=shell BLITZ_UNITS=1 bash blitz.sh run one.blz
[ "$RC" -eq 0 ] && [ "$OUT" = ran ] || fail "the shell's run from units needs no build/blz_run, status $RC" "$OUT"
run BLITZ_UNITS=1 BLITZ_TEST_ONLY="$H/only" bash blitz.sh test
[ "$RC" -eq 1 ] && [ "$(said)" -eq 1 ] || fail "a suite said it $(said) times, status $RC" "$OUT"
run BLITZ_RUN=shell BLITZ_UNITS=1 BLITZ_TEST_ONLY="$H/only" bash blitz.sh test
[ "$RC" -eq 0 ] && [ "$(said)" -eq 0 ] && [ "$(grep -cE "pass test_[abc]" <<< "$OUT")" -eq 3 ] || fail "the shell's suite from units, status $RC" "$OUT"
echo "without build/blz_run: said once, where it is asked for"

# ── What a run that was killed left goes with the next one ──────────────────
# A folder says of which start of which machine, pid namespace and process it is. One of a process that is
# over goes, one of a process that runs stays; and where that can't be asked, since a checkout or a cache may
# be on more machines than one, it goes after a day without a change.
[ "$(uname -s)" = Linux ] && [ -x "$REPO/build/blz_run" ] || { blz_part_not_here "what a killed \`blz run\` leaves (api_test_blz_run.sh)" "build/blz_run, which \`blz rebuild\` makes"; exit 0; }
ln -s "$REPO/build/blz_run" "$H/build/blz_run"
boot=$(tr -d - < /proc/sys/kernel/random/boot_id) space=$(stat -L -c %i /proc/self/ns/pid) other=0123456789abcdef0123456789abcdef
true & gone=$!; wait "$gone"
mkdir -p "$H/build/programs" "$H/cache/build"
for front in "$H/build/programs/." "$H/cache/build/"; do
    mkdir "$front$boot-$space-$gone-1" "$front$boot-$space-$$-1" "$front$boot-1-$gone-1" "$front$other-$space-$gone-1" \
        "$front$boot-1-$gone-2" "$front$other-$space-$gone-2"
    touch -d "25 hours ago" "$front$boot-1-$gone-2" "$front$other-$space-$gone-2" "$front$boot-$space-$$-1"
done
run BLITZ_UNITS=1 bash blitz.sh run one.blz
[ "$RC" -eq 0 ] && [ "$OUT" = ran ] || fail "a run beside folders of others, status $RC" "$OUT"
if command -v clang > /dev/null; then fronts=("$H/build/programs/." "$H/cache/build/"); else fronts=("$H/build/programs/."); fi
for front in "${fronts[@]}"; do
    for kept in "$boot-$space-$$-1" "$boot-1-$gone-1" "$other-$space-$gone-1"; do
        [ -d "$front$kept" ] || fail "$front$kept may be a live build's, and was removed" "$OUT"
    done
    for left in "$boot-$space-$gone-1" "$boot-1-$gone-2" "$other-$space-$gone-2"; do
        [ ! -e "$front$left" ] || fail "$front$left is nobody's, and was left" "$OUT"
    done
done
echo "what a killed run leaves: removed, and nothing that may be another machine's live build"
