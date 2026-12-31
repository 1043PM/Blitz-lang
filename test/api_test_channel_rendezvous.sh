#!/usr/bin/env bash
# A rendezvous send whose value a receiver has taken returns (#250).
#
# The shape the issue reports: N senders on one rendezvous channel, main takes
# ONE value, and then waits for the sender whose value it took to say so on a
# second channel. On the old runtime the taker's wake reached every sender,
# a sender still waiting to publish could take the slot first, and the sender
# whose value was gone re-checked "is the slot full", found it was, and slept
# on: main's second recv never returned. The program here runs that round
# ROUNDS times in one process, with two senders and with four; under a
# timeout, so a hang is a failure of this test and not a stuck suite.
#
# test/test_channel_rendezvous_many.blz holds the invariant (what every send
# and every recv reported, over many senders AND receivers); this test holds
# the reported symptom, the blocked send, which that test's resets would
# convert into a cancellation.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_channel_rendezvous.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

# One round is a few milliseconds; 300 of them well under a second. The
# limit is for a hang, which the old runtime reaches in the first rounds.
ROUNDS=300
HANG_S=30

cat > taken.blz <<'BLZ'
import "std/concurrency.blz"
import "std/os.blz"

fn sender(ch: Channel<i64>, done: Channel<i64>, tag: i64) -> Result<void> performs sync
    ch.send(tag)?
    done.send(tag)?
    return Ok()
end

// `senders` senders, one take: the sender whose value was taken reports.
fn one_round(senders: i64) -> Result<bool> performs sync
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    mut ch: Channel<i64> = Channel.new(&arena, 0)
    mut done: Channel<i64> = Channel.new(&arena, senders)
    for i in 0 .. senders
        spawn(arena) sender(ch, done, i + 1)
    end
    const got: i64 = ch.recv(&arena)?
    const who: i64 = done.recv(&arena)?
    arena.reset()
    return Ok(got == who)
end

fn main() performs sync
    mut args = Arena.new(1024)
    defer args.destroy()
    const senders: i64 = OS.getArg(&args, 1).toInt() ?? 2
    const rounds: i64 = OS.getArg(&args, 2).toInt() ?? 100
    mut wrong: i64 = 0
    for r in 0 .. rounds
        if one_round(senders)? == false
            wrong = wrong + 1
        end
    end
    println(f"rounds {rounds} wrong {wrong}")
end
BLZ
err="$("$BLITZC" run taken.blz taken.c 2>&1)" || fail "blitzc rejected taken.blz" "$err"
gcc $BLZ_CSEM -I "$REPO/lib" taken.c -o taken.bin -O0 -lm -lpthread -w 2>&1 || fail "gcc rejected taken.c"

for senders in 2 4; do
    OUT="$(timeout -k 2 "$HANG_S" ./taken.bin "$senders" "$ROUNDS" 2>taken.err)"
    rc=$?
    [ "$rc" -eq 124 ] && fail "$senders senders: a send whose value was taken did not return (killed after ${HANG_S} s)" "$(printf 'stdout:\n%s\nstderr:\n%s' "$OUT" "$(cat taken.err)")"
    [ "$rc" -eq 0 ] || fail "$senders senders: exited $rc" "$(printf 'stdout:\n%s\nstderr:\n%s' "$OUT" "$(cat taken.err)")"
    [ "$OUT" = "rounds $ROUNDS wrong 0" ] || fail "$senders senders: the sender that reported is not the one whose value was taken" "$OUT"
done

echo "channel rendezvous: a send returns once its own value is taken, $ROUNDS rounds with 2 and with 4 senders"
