#!/usr/bin/env bash
# A signal handler the runtime relies on is installed, or the program stops
# where it was to be installed, naming the signal and what it is for
# (lib/preamble.h, __BLZ_HANDLER). A failing sigaction is provoked by
# test/signal_install/deny_sigaction.c: a seccomp filter that makes
# rt_sigaction fail with EPERM, under which the program is exec'd.
#
# The program is test/ablated/unkept_destroy_stops_word.blz, whose every test needs the retire
# handler (an `unkept` free, then a use of what it freed). It is built two
# ways, as the launcher builds it: with the retire half alone (the handler is
# installed at the first unkept free) and with the stop chain too (the chain's
# handlers are installed at startup, when BLITZ_CRASH_FILE asks for a chain).
#   1. unfiltered, every test passes: the stops name the free;
#   2. filtered, each test stops at its free, naming SIGSEGV and what the
#      handler is for — not a bare SIGSEGV;
#   3. filtered with BLITZ_TEST_TIMEOUT set, the run stops naming SIGALRM;
#   4. the chain build, filtered, stops at startup naming SIGSEGV;
#   5. against a copy of lib/ whose install does not check, the filtered run
#      dies by the signal, as the runtime did before the check: rows 2-4 see
#      the difference.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
. "$REPO/tools/cflags.sh"
. "$REPO/tools/stop_chain.sh"
. "$REPO/tools/unchecked.sh"
case "$(uname -s)/$(uname -m)" in
    Linux/x86_64|Linux/aarch64) ;;
    *) blz_not_here "api_test_signal_install.sh" "Linux on x86-64 or AArch64, and this is $(uname -s)/$(uname -m)" ;;
esac
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_signal_install.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -12 <<< "$2"; FAILS=$((FAILS + 1)); }

if ! gcc -O1 -w "$REPO/test/signal_install/deny_sigaction.c" -o "$TMP/deny" 2> "$TMP/deny.cc"; then  # cflags: not Blitz-emitted C
    echo "FAIL: deny_sigaction.c did not compile"; cat "$TMP/deny.cc"; exit 1
fi
if ! (cd "$REPO" && BLITZ_HOME="$REPO" BLITZ_ABLATE=quiet,E_UNKEPT "$BLITZC" run test/ablated/unkept_destroy_stops_word.blz "$TMP/u.c") > "$TMP/fe.log" 2>&1; then
    echo "FAIL: unkept_destroy_stops_word.blz did not compile"; head -20 "$TMP/fe.log"; exit 1
fi
# build <out> <libdir> <flags...>
build() {
    local out="$1" lib="$2"; shift 2
    gcc $BLZ_CSEM -w -O0 -I "$lib" "$TMP/u.c" -o "$out" "$@" -lm -lpthread 2> "$out.cc" \
        || { fail "gcc rejected $(basename "$out")" "$(tail -5 "$out.cc")"; return 1; }
}
build "$TMP/retire" "$REPO/lib" $BLZ_CRETIRE || exit 1
build "$TMP/chain" "$REPO/lib" $BLZ_CRETIRE $BLZ_CCHAIN || exit 1
N=$(grep -c '^test "' "$REPO/test/ablated/unkept_destroy_stops_word.blz")

# 1. Unfiltered: the handler is there, and every stop names the free.
"$TMP/retire" > "$TMP/1.out" 2>&1
grep -q "^test result: ok. $N passed; 0 failed" "$TMP/1.out" \
    || fail "unfiltered, unkept_destroy_stops_word.blz does not pass" "$(cat "$TMP/1.out")"

# 2. Filtered: each test stops at its free, naming what could not be installed.
"$TMP/deny" "$TMP/retire" > "$TMP/2.out" 2>&1
GOT=$(grep -c 'FAILED: stopped with "unkept(sc\.\(reset\|destroy\)()) at test/ablated/unkept_destroy_stops_word\.blz:[0-9]*: cannot install the SIGSEGV handler (Operation not permitted), so a use of the memory this free retires would end the program unnamed"' "$TMP/2.out")
[ "$GOT" -eq "$N" ] || fail "filtered, $GOT of $N tests stopped at the free naming the SIGSEGV handler" "$(cat "$TMP/2.out")"
grep -q "stopped by signal" "$TMP/2.out" && fail "filtered, a test ended by a signal" "$(cat "$TMP/2.out")"

# 3. Filtered, with a time limit: the harness stops naming SIGALRM.
BLITZ_TEST_TIMEOUT=30 "$TMP/deny" "$TMP/retire" > "$TMP/3.out" 2>&1
RC=$?
{ [ "$RC" -eq 1 ] && grep -qF "test: cannot install the SIGALRM handler (Operation not permitted), so blz test --timeout could not end a test that runs past its limit" "$TMP/3.out"; } \
    || fail "filtered with a timeout, the run did not stop naming SIGALRM (exit $RC)" "$(cat "$TMP/3.out")"

# 4. The chain build, filtered: the chain's handlers stop the program at startup.
BLITZ_CRASH_FILE="$TMP/crash" "$TMP/deny" "$TMP/chain" > "$TMP/4.out" 2>&1
RC=$?
{ [ "$RC" -eq 1 ] && grep -qF "runtime: cannot install the SIGSEGV handler (Operation not permitted), so a fault of that kind would end the program unnamed, with no chain under it" "$TMP/4.out" \
  && ! grep -q "^running" "$TMP/4.out"; } \
    || fail "filtered, the chain build did not stop at startup naming SIGSEGV (exit $RC)" "$(cat "$TMP/4.out")"
# Unfiltered, the chain build passes.
BLITZ_CRASH_FILE="$TMP/crash" "$TMP/chain" > "$TMP/4u.out" 2>&1
grep -q "^test result: ok. $N passed; 0 failed" "$TMP/4u.out" \
    || fail "unfiltered, the chain build does not pass" "$(cat "$TMP/4u.out")"

# 5. Without the check, the same filtered run dies by the signal.
mkdir -p "$TMP/lib"
cp "$REPO"/lib/*.h "$TMP/lib/"
CHECK='    if (__builtin_expect(sigaction(sig, sa, NULL) != 0, 0))'
if [ "$(grep -cxF "$CHECK" "$TMP/lib/preamble.h")" -ne 1 ]; then
    fail "lib/preamble.h no longer has the one checked install this mutant takes out; update this test"
else
    sed -i 's/^    if (__builtin_expect(sigaction(sig, sa, NULL) != 0, 0))$/    if ((void)sigaction(sig, sa, NULL), 0)/' "$TMP/lib/preamble.h"
    if build "$TMP/mutant" "$TMP/lib" $BLZ_CRETIRE; then
        "$TMP/deny" "$TMP/mutant" > "$TMP/5.out" 2>&1
        grep -q "stopped by signal 11" "$TMP/5.out" \
            || fail "without the check, the filtered run did not die by SIGSEGV: rows 2-4 would not see a dropped install" "$(cat "$TMP/5.out")"
    fi
fi

if [ "$FAILS" -gt 0 ]; then
    echo "$FAILS failure(s)"
    exit 1
fi
echo "signal install: every handler the runtime relies on is installed or stops naming it (5 rows)"
exit 0
