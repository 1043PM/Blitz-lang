#!/usr/bin/env bash
# A stale string read on a platform the suite does not run on, judged: the
# stale-read program must stop with the runtime's report and a nonzero exit,
# and its SAFE control must run to the end.
#
#   tools/cross/stale_check.sh <dir>
#
# <dir> holds what the platform's job recorded for the two programs of
# test/stale_read/ it built with the lifetime family ablated (BLITZ_ABLATE, so
# the runtime check is the net under test, not L015):
#   a_every.rc / a_every.err     the exit status and stderr of the stale read
#                                (a string read after its arena's reset)
#   f_endslice.rc                the exit status of the SAFE control
# The stale read passes when its status is not 0 and a line of its stderr is
# exactly the stop's report:
#   stale: a string read at <site> lives in arena memory that was reset or destroyed after the string was made
# The control passes when its status is 0. A program that left no status — it
# did not build, or did not run — fails: a check that judged nothing is not a
# pass. Carriage returns (a Windows run's stderr) are dropped before judging.
#
# Prints `ok: …` or `FAIL: …` per program and exits 1 when either failed.
# Bash 3.2 (macOS's own) runs it.
set -u
D="${1:?usage: stale_check.sh <dir>}"
bad=0
REPORT='^stale: a string read at .+ lives in arena memory that was reset or destroyed after the string was made$'

rc_of() {   # rc_of <name>: its recorded status, or "" when it has none
    [ -f "$D/$1.rc" ] || return 0
    tr -d '\r[:space:]' < "$D/$1.rc"
}

rc=$(rc_of a_every)
err=""
[ -f "$D/a_every.err" ] && err=$(tr -d '\r' < "$D/a_every.err")
if [ -z "$rc" ]; then
    echo "FAIL: a_every: no exit status recorded — it did not build or did not run"; bad=1
elif [ "$rc" = 0 ]; then
    echo "FAIL: a_every: the stale read ran to the end (exit 0)"; bad=1
elif ! grep -Eq "$REPORT" <<< "$err"; then
    echo "FAIL: a_every: exit $rc, but its stderr has no stale-read report:"
    sed -n '1,5p' <<< "$err"
    bad=1
else
    echo "ok: a_every: $(grep -E "$REPORT" <<< "$err" | sed -n 1p) (exit $rc)"
fi

rc=$(rc_of f_endslice)
if [ -z "$rc" ]; then
    echo "FAIL: f_endslice: no exit status recorded — it did not build or did not run"; bad=1
elif [ "$rc" != 0 ]; then
    echo "FAIL: f_endslice: the SAFE control stopped (exit $rc)"; bad=1
else
    echo "ok: f_endslice: the SAFE control ran to the end"
fi
exit "$bad"
