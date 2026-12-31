#!/usr/bin/env bash
# `trace machines`: a transition event's "from" is the state the machine was IN
# when the event fired, for every transition shape.
#
# The defect this pins (2026-09-29): a multi-origin arm `on shutdown: Closed |
# Open -> Off` traced "from" as its FIRST listed source, a literal fixed at
# codegen time, so a `shutdown` fired from Open reported "from":"Closed". The
# state is now read off `self->state` when the event fires.
#
# Rows: each source of a multi-origin arm (the first is the control — it was
# right before the fix too, and must stay right), a three-source arm fired from
# its last source, a single-source arm, and a contracted transition (the second
# emission shape, with a parameter and a `require`).
#
# Every event fired is traced, whichever way it goes: an event fired from a
# state it does not leave is REFUSED — the machine stays put and the call
# returns an Error — and traces as `"trace":"refused"` with the state it was
# fired from and no `to`. It used to trace nothing, so a refused event read in
# the trace as if it had never been fired. Both emission shapes are covered: a
# multi-origin arm fired from its own destination, and a contracted transition
# with a parameter fired after the machine left its source.
#
# Trace events go to stderr, which is why this is an API test and not a `test`
# block. Receives the compiler binary as $1 (same harness contract as
# api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_trace_from.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

cat > trace_from.blz <<'EOF'
trace machines

machine Door
    state Closed
    state Open
    state Off terminal
    on open: Closed -> Open
    on shutdown: Closed | Open -> Off
end

machine Pump
    state Idle
    state Priming
    state Running
    state Off terminal
    on prime: Idle -> Priming
    on run: Priming -> Running
    on stop: Idle | Priming | Running -> Off
end

machine Account
    state Active
    state Closed terminal
    on withdraw(amount: i64): Active -> Active
        require amount > 0
    end
    on close: Active -> Closed
end

fn main()
    mut a = Door { state: Door.Closed }
    a.shutdown()?

    mut b = Door { state: Door.Closed }
    b.open()?
    b.shutdown()?

    mut p = Pump { state: Pump.Idle }
    p.prime()?
    p.run()?
    p.stop()?

    mut c = Account { state: Account.Active }
    const w: Result<void> = c.withdraw(5)
    if not w.ok println("withdraw failed") end
    c.close()?

    const again: Result<void> = b.shutdown()
    if not again.ok println("rejected") end

    const late: Result<void> = c.withdraw(1)
    if not late.ok println("rejected") end
end
EOF

"$BLITZC" run trace_from.blz trace_from.c 2>/dev/null || fail "the traced program was rejected"
gcc $BLZ_CSEM -I "$REPO/lib" trace_from.c -o trace_from.bin -O0 -lm -w || fail "gcc rejected the traced program"
OUT="$(./trace_from.bin 2>/dev/null)"
ERR="$(./trace_from.bin 2>&1 >/dev/null)"
[ "$OUT" = "$(printf 'rejected\nrejected')" ] || fail "the program's own output changed" "$OUT"

EXPECTED='{"trace":"transition","machine":"Door","event":"shutdown","from":"Closed","to":"Off"}
{"trace":"transition","machine":"Door","event":"open","from":"Closed","to":"Open"}
{"trace":"transition","machine":"Door","event":"shutdown","from":"Open","to":"Off"}
{"trace":"transition","machine":"Pump","event":"prime","from":"Idle","to":"Priming"}
{"trace":"transition","machine":"Pump","event":"run","from":"Priming","to":"Running"}
{"trace":"transition","machine":"Pump","event":"stop","from":"Running","to":"Off"}
{"trace":"transition","machine":"Account","event":"withdraw","from":"Active","to":"Active"}
{"trace":"transition","machine":"Account","event":"close","from":"Active","to":"Closed"}
{"trace":"refused","machine":"Door","event":"shutdown","from":"Off"}
{"trace":"refused","machine":"Account","event":"withdraw","from":"Closed"}'

[ "$ERR" = "$EXPECTED" ] || fail "trace events differ from the states each event fired from" \
    "$(diff <(printf '%s\n' "$EXPECTED") <(printf '%s\n' "$ERR"))"

echo "ok: every fired event is traced, with the state it fired from"
