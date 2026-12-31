#!/usr/bin/env bash
# A traced program writes no trace record while the thread holds a runtime lock
# (R76 P7, V0.2): observing a program must not be able to stop it.
#
# The defect this pins: every `send`/`recv` record was written INSIDE the
# channel's mutex, a `spawn` and a `cancel` inside the arena's, and a slab's
# `reset` (under --trace=arenas) inside the channel's again. stderr is a pipe
# whenever something reads the trace; when that reader stops reading, the write
# blocks — holding the lock — and every other task that needs the channel or the
# arena stops with it, including one that traces nothing.
#
# Two oracles:
#   1. BEHAVIOURAL — the trace goes to a pipe nobody reads. A producer and a
#      consumer fill it and block in their writes. The main thread then takes
#      the same channel's lock and the same arena's lock two thousand times,
#      through two operations that are not traced, and leaves a file behind.
#      It finishes only if no blocked writer holds either lock. Then the pipe
#      is drained and every record must be there: deferring a write loses none.
#   2. STRUCTURAL — lib/ takes and releases its locks only through the wrappers
#      that count them for the trace writer, and prints a trace record only
#      through that writer; so the next lock, and the next record, obey the
#      rule without anyone remembering it.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
# BLZ_TEST_LIB: the runtime to compile against (the checkout's; a mutation run names another).
LIB="${BLZ_TEST_LIB:-$REPO/lib}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_trace_nolock.XXXXXX")"
BIN_PID=""
cleanup() { [ -n "$BIN_PID" ] && kill -9 "$BIN_PID" 2>/dev/null; rm -rf "$TMP"; }
trap cleanup EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
command -v jq >/dev/null || fail "jq is required to parse the trace"

# ── 2. structural (first: it needs no build) ────────────────────────────────
RAW="$(grep -nE 'pthread_mutex_(lock|unlock|trylock)\(|pthread_cond_(timed)?wait\(' "$REPO"/lib/*.h | grep -v '// rt-lock: ' | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)"
[ -z "$RAW" ] || fail "lib/ takes a lock or waits on a condition outside __blitz_rt_lock / __blitz_rt_unlock / __blitz_rt_wait — a trace record made under it would be written under it" "$RAW"
DIRECT="$(grep -nE '(printf|puts|write)[a-z_]*\([^;]*\{\\"trace\\"' "$REPO"/lib/*.h | grep -v '__blitz_trace_record(' || true)"
[ -z "$DIRECT" ] || fail "lib/ prints a trace record without the trace writer (__blitz_trace_record)" "$DIRECT"
[ "$(grep -c '__blitz_trace_record("{\\"trace\\"' "$REPO/lib/preamble.h")" -ge 5 ] || fail "the structural oracle found no trace records in lib/preamble.h — it would be vacuous"

# ── 1. behavioural ──────────────────────────────────────────────────────────
MESSAGES=3000
cat > nolock.blz <<EOF
import "std/concurrency.blz"

// The one file main writes when it got through (R73 D1: a program that
// writes says where).
allow sync, time, fs path("watched.txt")

fn producer(ch: Channel<string>) -> Result<void> performs sync
    for i in 0 .. $MESSAGES
        ch.send("a payload that lives in the channel's slab")?
    end
    return Ok()
end

fn consumer(ch: Channel<string>) -> Result<void> performs sync
    mut mine = Arena.new(4096)
    defer mine.destroy()
    mut seen: i64 = 0
    for i in 0 .. $MESSAGES
        const s: string = ch.recv(&mine)?
        seen = seen + s.length
        mine.reset()
    end
    return Ok()
end

fn main() performs sync, time, fs
    mut arena = Arena.new(256 * 1024)
    defer arena.destroy()
    mut ch: Channel<string> = Channel.new(&arena, 4)
    spawn(arena) producer(ch)
    spawn(arena) consumer(ch)
    // Long enough for the two tasks to fill the pipe and block in a write.
    Time.sleepMillis(1500)
    mut footprint: i64 = 0
    for i in 0 .. 2000
        // The channel's mutex, then the arena's meta_mutex — neither op is traced.
        footprint = footprint + ch.slabFootprint()
        arena.checkCancelled()?
    end
    File.write("watched.txt", "the locks were free")?
end
EOF
err="$("$BLITZC" run nolock.blz nolock.c --trace=all 2>&1)" || fail "blitzc rejected the program" "$err"
gcc $BLZ_CSEM -I "$LIB" nolock.c -o nolock.bin -O0 -lm -lpthread -w 2>&1 || fail "gcc rejected the program"

mkfifo err.fifo
./nolock.bin > out.txt 2> err.fifo &
BIN_PID=$!
exec 9< err.fifo            # a reader that reads nothing: the pipe fills and stays full
for _ in $(seq 1 ${BLZ_TEST_WAIT:-600}); do
    [ -f watched.txt ] && break
    kill -0 "$BIN_PID" 2>/dev/null || break
    sleep 0.1
done
if [ ! -f watched.txt ]; then
    fail "with the trace's reader stalled, the main thread could not take the channel's and the arena's locks — a blocked trace write holds one"
fi
cat <&9 > err.txt           # now read: the blocked writers go on, the program ends
exec 9<&-
wait "$BIN_PID"; rc=$?
BIN_PID=""
[ "$rc" = "0" ] || fail "the program exited $rc once its trace was read" "$(tail -5 err.txt)"

# The pipe did fill: the trace is larger than any pipe buffer the test could have been given.
BYTES="$(wc -c < err.txt)"
[ "$BYTES" -gt 262144 ] || fail "the trace is only $BYTES bytes — the pipe never filled, so nothing above was tested"
# Nothing was dropped and no line was torn: every line is a record, and every op is there.
BADLINES="$(jq -cR 'fromjson? // "torn" | select(. == "torn")' err.txt | wc -l)"
[ "$BADLINES" = "0" ] || fail "$BADLINES trace lines are not whole JSON records"
COUNTS="$(jq -r 'select(.trace == "concurrency") | .op' err.txt | LC_ALL=C sort | uniq -c | tr -s ' \n' ' ')"
[ "$COUNTS" = " 2 join $MESSAGES recv $MESSAGES send 2 spawn " ] || fail "records were lost or repeated" "$COUNTS"
SEQ="$(jq -s '[ .[] | select(.op == "send" or .op == "recv") | .seq ] | sort == [ range(1; '"$((MESSAGES * 2 + 1))"') ]' err.txt)"
[ "$SEQ" = "true" ] || fail "the channel's op numbers are not 1..$((MESSAGES * 2))"
# The slab resets made under the channel's lock were written too (--trace=all).
[ "$(jq -r 'select(.trace == "arena" and .op == "reset") | .op' err.txt | wc -l)" -ge "$MESSAGES" ] \
    || fail "the slab resets a recv makes under the channel lock are missing from the trace"

echo "ok: no trace write under a runtime lock ($BYTES bytes of trace behind a stalled reader, none lost)"
