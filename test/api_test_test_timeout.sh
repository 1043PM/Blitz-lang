#!/usr/bin/env bash
# `blz test --timeout=<seconds>` (R70 D10): an author-declared wall-clock
# limit per test, off by default. A test child past the limit is killed and
# FAILS with a reason naming the limit (`timed out after 1s`); the suite goes on
# to the next test, never a stuck suite. A `stops` test that hangs fails the
# same way. Without the flag no limit exists, and a slow test under a larger
# limit passes.
#
# Needs the api_test shape: the subject is the harness's verdict on a body that
# never returns, and the launcher's handling of the flag — neither can be a
# test block of the suite that runs this.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && [ ! -f "$BLITZC" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
[ -f "$BLITZC" ] || fail "no compiler at $BLITZC"
BLITZC="$(cd -- "$(dirname -- "$BLITZC")" && pwd)/$(basename -- "$BLITZC")"   # absolute: the programs are built from the scratch directory
cd "$TMP" || fail "cannot cd to the scratch directory"
export BLITZ_HOME="$REPO"      # the prelude resolves through it when the compiler runs outside the checkout

# The limit lives in the harness, which forks a process per test; where none
# can be made the limit cannot be applied, and this test has nothing to check.
printf '#include <unistd.h>\nint main(void){return fork() < 0;}\n' > probe.c
gcc probe.c -o probe 2>/dev/null && ./probe || { . "$REPO/tools/unchecked.sh"; blz_not_here "api_test_test_timeout.sh" "fork"; }   # cflags: not Blitz-emitted C

# build <name>: compile the test file $name.blz to $name.exe, as `blz test` does.
build() {
    "$BLITZC" "$1.blz" "$1.c" > "$1.fe" 2>&1 || { cat "$1.fe"; fail "$1: the front end rejected the test file"; }
    gcc $BLZ_CSEM -I "$REPO/lib" "$1.c" -o "$1.exe" -O0 -lm -w || fail "$1: gcc rejected the test file"
}

# ── 1. A test that never returns fails, naming the limit, and the suite goes on
cat > hang.blz <<'BLZ'
import "std/concurrency.blz"

test "fast passes"
    assertEq(1, 1)?
end

test "loops forever" performs time
    println("entered")
    loop
        Time.sleepMillis(10)
    end
end

test "after the hang, still runs"
    println("after")
    assertEq(2, 2)?
end

test "a stops test that hangs fails too" stops "precondition" performs time
    loop
        Time.sleepMillis(10)
    end
end
BLZ
build hang
rc=0
start=$(date +%s)
BLITZ_TEST_TIMEOUT=1 ./hang.exe > hang.out 2>&1 || rc=$?
elapsed=$(( $(date +%s) - start ))
[ "$rc" -ne 0 ] || fail "hang: a suite with timed-out tests exited 0"
[ "$elapsed" -lt 10 ] || fail "hang: the run took ${elapsed}s — the limit did not end the hanging tests"
cat > hang.want <<'WANT'
running 4 tests
test fast passes ... ok
test loops forever ... entered
FAILED: timed out after 1s
test after the hang, still runs ... after
ok
test a stops test that hangs fails too ... FAILED: timed out after 1s, with no report to contain "precondition"

test result: FAILED. 2 passed; 2 failed
WANT
diff hang.want hang.out > hang.diff || { cat hang.diff; fail "hang: the harness did not report the timed-out tests as expected"; }

# ── 2. No limit without the flag; a slow test under a larger limit passes ────
cat > slow.blz <<'BLZ'
import "std/concurrency.blz"

test "slow but finishes" performs time
    Time.sleepMillis(1500)
    assertEq(1, 1)?
end
BLZ
build slow
./slow.exe > slow_nolimit.out 2>&1 || fail "slow: without the flag a 1.5 s test must pass: $(cat slow_nolimit.out)"
grep -q "test result: ok. 1 passed; 0 failed" slow_nolimit.out || fail "slow: without the flag: $(tail -n 1 slow_nolimit.out)"
BLITZ_TEST_TIMEOUT=5 ./slow.exe > slow_limit.out 2>&1 || fail "slow: under --timeout=5 a 1.5 s test must pass: $(cat slow_limit.out)"
grep -q "test result: ok. 1 passed; 0 failed" slow_limit.out || fail "slow: under a larger limit: $(tail -n 1 slow_limit.out)"
# And the control: the same test under a smaller limit is the one that times out.
rc=0
BLITZ_TEST_TIMEOUT=1 ./slow.exe > slow_short.out 2>&1 || rc=$?
[ "$rc" -ne 0 ] || fail "slow: under --timeout=1 a 1.5 s test must fail"
grep -q "FAILED: timed out after 1s" slow_short.out || fail "slow: under --timeout=1: $(cat slow_short.out)"

# ── 3. The launcher: the flag reaches the harness, and a bad value is refused ─
cat > one.blz <<'BLZ'
import "std/concurrency.blz"

test "hangs" performs time
    loop
        Time.sleepMillis(10)
    end
end
BLZ
rc=0
"$REPO/blitz.sh" test one.blz --timeout=1 > launcher.out 2> launcher.err || rc=$?
[ "$rc" -ne 0 ] || fail "launcher: blz test --timeout=1 on a hanging test exited 0"
grep -q "FAILED: timed out after 1s" launcher.out || fail "launcher: the harness did not report the limit: $(cat launcher.out launcher.err)"
for bad in --timeout=0 --timeout=abc --timeout= --timeout=-3 --timeout=2s; do
    rc=0
    "$REPO/blitz.sh" test one.blz "$bad" > bad.out 2> bad.err || rc=$?
    [ "$rc" -eq 1 ] || fail "launcher: '$bad' must be refused with exit 1, got $rc"
    grep -q "E_FLAG_VALUE: --timeout takes a positive integer" bad.err || fail "launcher: '$bad' must be E_FLAG_VALUE, got: $(cat bad.err)"
done
# The suite run takes it too (no file: the checkout is the subject), so the
# value is judged before anything runs; and a command that runs no test
# harness does not take it.
rc=0
"$REPO/blitz.sh" test --timeout=0 > suite_bad.out 2> suite_bad.err || rc=$?
[ "$rc" -eq 1 ] || fail "launcher: blz test --timeout=0 must be refused with exit 1, got $rc"
grep -q "E_FLAG_VALUE: --timeout takes a positive integer" suite_bad.err || fail "launcher: suite --timeout=0: $(cat suite_bad.err)"
printf 'fn main()\n    println("hi")\nend\n' > run.blz
rc=0
"$REPO/blitz.sh" run run.blz --timeout=1 > run.out 2> run.err || rc=$?
[ "$rc" -eq 1 ] || fail "launcher: blz run --timeout=1 must be refused with exit 1, got $rc"
grep -q "E_UNKNOWN_FLAG: '--timeout=1'" run.err || fail "launcher: blz run --timeout=1: $(cat run.err)"

echo "PASS api_test_test_timeout.sh"
