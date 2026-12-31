#!/usr/bin/env bash
# `--trace=concurrency` records every spawn, send, recv, join and cancel, one
# JSON line each on stderr — and writes none of them while the thread holds a
# runtime lock, so the ORDER OF THE LINES is each thread's own program order
# and nothing more (R76 V0.2).
#
# The schema (docs/ai/CLI.md "Structured Concurrency Flags"):
#   {"trace":"concurrency","op":"spawn", "task":N,"by":W,"at":"<file>:<line>"}
#   {"trace":"concurrency","op":"send",  "task":W,"channel":C,"seq":S,"bytes":B,"at":"file:line"}
#   {"trace":"concurrency","op":"recv",  "task":W,"channel":C,"seq":S,"bytes":B,"at":"file:line"}
#   {"trace":"concurrency","op":"join",  "task":N,"by":W}
#   {"trace":"concurrency","op":"cancel","task":N,"by":W}
#   {"trace":"concurrency","op":"error","task":W,"at":"<file>:<line>"}
#   {"trace":"concurrency","op":"dropped","task":W,"at":"<file>:<line>"}
#   {"trace":"concurrency","op":"send"|"recv","task":W,"channel":C|null,"refused":"R002","at":"<file>:<line>"}
# W is the task whose thread made the record: `task` on a send or a recv, `by`
# on the three records that are ABOUT another task; `error` and `dropped` are
# pinned by api_test_task_error.sh. A `refused` send or recv is
# an op the runtime turned down (R002), not one that happened: it takes no `seq`. Task and channel ids are
# process-wide sequence numbers (the main thread is task 0), so a program whose
# spawns happen in one order traces the same records on every run.
#
# What a reader may rely on, and what `same_trace` below checks:
#   1. the records one task wrote are in its program order;
#   2. a task's spawn record precedes every record it wrote, its join follows;
#   3. on a channel, `seq` numbers the completed ops 1..n in the order they
#      happened under the channel's lock — so a recv never has a smaller number
#      than the send whose value it takes — whatever order their lines are in.
# The expected traces below are written in one legal order; a run may print the
# records of different tasks interleaved differently, and is compared by 1-3.
#
# The defects this pins: only `spawn` was emitted, naming the task by address
# (reused after a reset); send/recv/join/cancel were documented and never
# written. Then: each record was written INSIDE the lock it describes, so a
# reader that stopped reading stderr stopped every task that needed that lock
# (test/api_test_trace_no_lock.sh pins that side).
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_trace_conc.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

# build <name> [blitzc flags...]: compile <name>.blz to ./<name>.bin.
build() {
    local name="$1"; shift
    local err
    err="$("$BLITZC" run "$name.blz" "$name.c" "$@" 2>&1)" || fail "blitzc rejected $name.blz" "$err"
    gcc $BLZ_CSEM -I "$REPO/lib" "$name.c" -o "$name.bin" -O0 -lm -lpthread -w 2>&1 \
        || fail "gcc rejected $name.c"
}
# The concurrency trace lines a run wrote to stderr.
events() { grep -F '"trace":"concurrency"' "$1" || true; }
# The task whose thread made a record.
WRITER='(if .op == "send" or .op == "recv" then .task else .by end)'
# trace_order <file of records>: empty when the records satisfy rules 2 and 3,
# else one line per violation.
trace_order() {
    jq -rs '
        [ .[] | select(.trace == "concurrency") ] as $e
        | ( [ range(0; $e | length) as $i | $e[$i] | select(.op == "spawn") | {key: (.task | tostring), value: $i} ] | from_entries ) as $spawn
        | ( [ range(0; $e | length) as $i | $e[$i] | select(.op == "join")  | {key: (.task | tostring), value: $i} ] | from_entries ) as $join
        | ( range(0; $e | length) as $i | $e[$i] | '"$WRITER"' as $w
            | select($w != 0)
            | ( if ($spawn[$w | tostring] // -1) == -1 or $spawn[$w | tostring] > $i then "record \($i) of task \($w) is not after its spawn" else empty end ),
              ( if ($join[$w | tostring] // ($e | length)) < $i then "record \($i) of task \($w) is after its join" else empty end ) ),
          ( $e | map(select((.op == "send" or .op == "recv") and (.refused | not))) | group_by(.channel)[] | sort_by(.seq)
            | . as $ops
            | ( if ([ $ops[].seq ] != [ range(1; ($ops | length) + 1) ]) then "channel \($ops[0].channel): seq is not 1..n: \([ $ops[].seq ])" else empty end ),
              ( foreach $ops[] as $o ({s: 0, r: 0}; if $o.op == "send" then .s += 1 else .r += 1 end;
                    if .r > .s then "channel \($o.channel): recv seq \($o.seq) precedes its send" else empty end ) ) )
    ' "$1"
}
# same_trace <expected text> <file a run wrote> <what failed>: the run's records
# are the expected ones, each task's in the expected order (rule 1), and rules 2
# and 3 hold. The expected text is itself checked by 2 and 3, so it cannot pin
# an order the rules forbid.
same_trace() {
    local want="$1" got_file="$2" what="$3" w
    events "$got_file" > got.trace
    printf '%s\n' "$want" > want.trace
    [ "$(LC_ALL=C sort want.trace)" = "$(LC_ALL=C sort got.trace)" ] \
        || fail "$what: not the expected records (< expected, > traced)" "$(diff <(LC_ALL=C sort want.trace) <(LC_ALL=C sort got.trace))"
    for w in $(jq -r "$WRITER" want.trace | LC_ALL=C sort -u); do
        [ "$(jq -c "select($WRITER == $w)" want.trace)" = "$(jq -c "select($WRITER == $w)" got.trace)" ] \
            || fail "$what: the records task $w wrote are not in its program order" "$(printf 'expected:\n%s\ngot:\n%s' "$(cat want.trace)" "$(cat got.trace)")"
    done
    [ -z "$(trace_order want.trace)" ] || fail "$what: the EXPECTED trace breaks the ordering rules" "$(trace_order want.trace)"
    [ -z "$(trace_order got.trace)" ] || fail "$what: the trace breaks the ordering rules" "$(printf '%s\n%s' "$(trace_order got.trace)" "$(cat got.trace)")"
}
# The checker is not vacuous: each rule rejects a trace that breaks it.
printf '%s\n' '{"trace":"concurrency","op":"send","task":1,"channel":1,"seq":1,"bytes":8}' \
              '{"trace":"concurrency","op":"spawn","task":1,"by":0,"at":"x.blz:1"}' > bad.trace
[ -n "$(trace_order bad.trace)" ] || fail "trace_order accepted a record ahead of its task's spawn"
printf '%s\n' '{"trace":"concurrency","op":"recv","task":0,"channel":1,"seq":1,"bytes":8}' \
              '{"trace":"concurrency","op":"send","task":0,"channel":1,"seq":2,"bytes":8}' > bad.trace
[ -n "$(trace_order bad.trace)" ] || fail "trace_order accepted a recv numbered before its send"
printf '%s\n' '{"trace":"concurrency","op":"send","task":0,"channel":1,"seq":1,"bytes":8}' \
              '{"trace":"concurrency","op":"recv","task":0,"channel":1,"seq":3,"bytes":8}' > bad.trace
[ -n "$(trace_order bad.trace)" ] || fail "trace_order accepted a gap in a channel's seq"
# ...and accepts a recv LINE printed ahead of its send's, which a run may do.
printf '%s\n' '{"trace":"concurrency","op":"recv","task":0,"channel":1,"seq":2,"bytes":8}' \
              '{"trace":"concurrency","op":"send","task":0,"channel":1,"seq":1,"bytes":8}' > ok.trace
[ -z "$(trace_order ok.trace)" ] || fail "trace_order rejected a legal line order" "$(trace_order ok.trace)"

# ── all five events, exactly ─────────────────────────────────────────────────
# `exchange` closes its arena with destroy, which awaits the producer: its join
# is a completion. `cancel_idle` resets while the waiter is blocked in recv on a
# channel nothing sends to (or has not started yet — either way it has not
# finished when `cancelling` is raised), so it is cancelled, wakes, and is
# joined. Destroy would await it for the whole grace period first. How far it had
# got is the scheduler's, and the trace says it: `dropped` before its first line,
# a refused recv before the wait. That one record is set aside (`settled`).
settled() { events "$1" | jq -c 'select((.op == "dropped" or (.op == "recv" and .refused == "R002")) and .task == 2 | not)' > "$1.settled"; }
cat > conc.blz <<'EOF'
import "std/concurrency.blz"

fn producer(ch: Channel<i64>) -> Result<void> performs sync
    ch.send(7)?
    return Ok()
end

fn waiter(ch: Channel<i64>) -> Result<void> performs sync
    mut warena = Arena.new(1024)
    defer warena.destroy()
    const v: i64 = ch.recv(&warena)?
    println(v)
    return Ok()
end

fn exchange() -> Result<i64> performs sync
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    mut ch: Channel<i64> = Channel.new(&arena, 1)
    spawn(arena) producer(ch)
    return ch.recv(&arena)
end

fn cancel_idle() performs sync
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    mut idle: Channel<i64> = Channel.new(&arena, 1)
    spawn(arena) waiter(idle)
    arena.reset()
end

fn main() performs sync
    println(exchange() ?? -1)
    cancel_idle()
    println("done")
end
EOF
EXPECTED='{"trace":"concurrency","op":"spawn","task":1,"by":0,"at":"conc.blz:20"}
{"trace":"concurrency","op":"send","task":1,"channel":1,"seq":1,"bytes":8,"at":"conc.blz:4"}
{"trace":"concurrency","op":"recv","task":0,"channel":1,"seq":2,"bytes":8,"at":"conc.blz:21"}
{"trace":"concurrency","op":"join","task":1,"by":0}
{"trace":"concurrency","op":"spawn","task":2,"by":0,"at":"conc.blz:28"}
{"trace":"concurrency","op":"cancel","task":2,"by":0}
{"trace":"concurrency","op":"join","task":2,"by":0}'

build conc --trace=concurrency
OUT="$(./conc.bin 2>err.txt)" || fail "the traced program exited non-zero" "$(cat err.txt)"
[ "$OUT" = "$(printf '7\ndone')" ] || fail "the traced program printed the wrong output" "$OUT"
settled err.txt
[ $(($(events err.txt | wc -l) - $(wc -l < err.txt.settled))) -le 1 ] || fail "a cancelled task has two accounts of where it was" "$(cat err.txt)"
same_trace "$EXPECTED" err.txt.settled "--trace=concurrency, all five events"
jq -e . err.txt >/dev/null 2>&1 || fail "a trace line is not JSON" "$(cat err.txt)"

# The source declaration reads the same mode table and emits the same lines.
{ echo "trace concurrency"; cat conc.blz; } > conc_decl.blz
build conc_decl
./conc_decl.bin >/dev/null 2>err_decl.txt || fail "the 'trace concurrency' program exited non-zero" "$(cat err_decl.txt)"
sed 's/conc_decl\.blz:\([0-9]*\)/conc.blz:\1/' err_decl.txt > err_decl_named.txt
settled err_decl_named.txt
# One line longer: the declaration shifts every source line by one.
same_trace "$(printf '%s' "$EXPECTED" | sed 's/conc\.blz:21"/conc.blz:22"/; s/conc\.blz:20"/conc.blz:21"/; s/conc\.blz:28"/conc.blz:29"/; s/conc\.blz:4"/conc.blz:5"/')" err_decl_named.txt.settled \
    "'trace concurrency' in source"

# Untraced, the program writes no event at all.
build conc
./conc.bin >/dev/null 2>err_off.txt || fail "the untraced program exited non-zero"
[ -z "$(events err_off.txt)" ] || fail "an untraced program emitted concurrency events" "$(cat err_off.txt)"

# ── a rendezvous channel traces the same pair ────────────────────────────────
cat > rdv.blz <<'EOF'
import "std/concurrency.blz"

fn say(ch: Channel<i64>) -> Result<void> performs sync
    ch.send(42)?
    return Ok()
end

fn main() performs sync
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    mut ch: Channel<i64> = Channel.new(&arena, 0)
    spawn(arena) say(ch)
    println(ch.recv(&arena)?)
end
EOF
build rdv --trace=concurrency
./rdv.bin >/dev/null 2>err_rdv.txt || fail "the rendezvous program exited non-zero" "$(cat err_rdv.txt)"
RDV='{"trace":"concurrency","op":"spawn","task":1,"by":0,"at":"rdv.blz:12"}
{"trace":"concurrency","op":"send","task":1,"channel":1,"seq":1,"bytes":8,"at":"rdv.blz:4"}
{"trace":"concurrency","op":"recv","task":0,"channel":1,"seq":2,"bytes":8,"at":"rdv.blz:13"}
{"trace":"concurrency","op":"join","task":1,"by":0}'
same_trace "$RDV" err_rdv.txt "a rendezvous send/recv"

# ── R001: a task that outlives the grace period stops the program ───────────
# The sleeper signals that it is inside its body, so the reset finds it running
# and it cannot finish inside a 100 ms grace. R001 stops the program at the
# reset: the reset never returns, because returning would hand the memory the
# task is still reading to the next allocation. The cancel is the task's last
# event; no join follows.
# EVIDENCE(memint-r001): a task past the grace period stops the program with R001
cat > overdue.blz <<'EOF'
import "std/concurrency.blz"

fn sleeper(ch: Channel<i64>) -> Result<void> performs sync, time
    ch.send(1)?
    Time.sleepMillis(5000)
    return Ok()
end

fn main() performs sync, time
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    mut started: Channel<i64> = Channel.new(&arena, 1)
    spawn(arena) sleeper(started)
    const s: i64 = started.recv(&arena)?
    arena.reset()
    println("reset returned")
end
EOF
build overdue --trace=concurrency --task-grace-ms=100
OUT="$(./overdue.bin 2>err_overdue.txt)" && fail "an overdue task did not stop the program" "$OUT"
[ -z "$OUT" ] || fail "the reset returned past an overdue task" "$OUT"
# EVIDENCE(memory-r001): a task past the grace period stops the program
grep -qF '"error":"R001"' err_overdue.txt || fail "an overdue task stopped the program without R001" "$(cat err_overdue.txt)"
OVERDUE='{"trace":"concurrency","op":"spawn","task":1,"by":0,"at":"overdue.blz:13"}
{"trace":"concurrency","op":"send","task":1,"channel":1,"seq":1,"bytes":8,"at":"overdue.blz:4"}
{"trace":"concurrency","op":"recv","task":0,"channel":1,"seq":2,"bytes":8,"at":"overdue.blz:14"}
{"trace":"concurrency","op":"cancel","task":1,"by":0}'
same_trace "$OVERDUE" err_overdue.txt "the cancel as an overdue task's last event"

# ── order: nothing a task does is traced before its spawn or after its join ──
# Fifty tasks each send at once, racing their own spawn line. The spawn record
# is written by the spawner once it has released the arena's lock, and the new
# task waits at the spawn gate until it is out; with the gate removed, 124 of 300 runs
# traced a send ahead of its spawn (with it, 0 of 300). The fifty sends and fifty recvs share one
# channel: their LINES interleave freely, and `seq` still numbers them 1..100
# with every recv after a send (rule 3).
cat > order.blz <<'EOF'
import "std/concurrency.blz"

fn quick(ch: Channel<i64>) -> Result<void> performs sync
    ch.send(1)?
    return Ok()
end

fn main() performs sync
    mut arena = Arena.new(256 * 1024)
    defer arena.destroy()
    mut ch: Channel<i64> = Channel.new(&arena, 64)
    for i in 0 .. 50
        spawn(arena) quick(ch)
    end
    mut total: i64 = 0
    for i in 0 .. 50
        total = total + ch.recv(&arena)?
    end
    println(total)
end
EOF
build order --trace=concurrency
for run in $(seq 1 100); do
    ./order.bin >/dev/null 2>err_order.txt || fail "the ordering program exited non-zero (run $run)" "$(cat err_order.txt)"
    events err_order.txt > got.trace
    BAD="$(trace_order got.trace)"
    [ -z "$BAD" ] || fail "run $run traced an event out of order" "$(printf '%s\n%s' "$BAD" "$(cat got.trace)")"
    COUNTS="$(jq -r '.op' got.trace | LC_ALL=C sort | uniq -c | tr -s ' \n' ' ')"
    [ "$COUNTS" = " 50 join 50 recv 50 send 50 spawn " ] || fail "run $run lost or repeated a record" "$COUNTS"
done

# ── a refused op: R002, at the author's call ────────────────────────────────
# A send and a recv on a channel whose arena was reset are refused with R002, an
# Error the program may drop: the trace records each where the program asked —
# its own line, not std/'s, through the site a std/ body hands on — so a reader
# sees the refusal and not only an Error that went nowhere. Once the reset has
# freed the channel, no channel number is left to name: `channel` is null.
cat > refused.blz <<'EOF'
import "std/concurrency.blz"

fn main()
    mut a = Arena.new(1024)
    const x: Channel<i64> = Channel.new(&a, 8)
    a.reset()
    const r: Result<void> = x.send(1)
    println(r.ok)
    const q: Result<i64> = x.recv(&a)
    println(q.ok)
    a.destroy()
end
EOF
build refused --trace=concurrency
OUT="$(./refused.bin 2>err_refused.txt)" || fail "the refused program exited non-zero" "$(cat err_refused.txt)"
[ "$OUT" = "$(printf 'false\nfalse')" ] || fail "a refused op did not return its Error" "$OUT"
REFUSED='{"trace":"concurrency","op":"send","task":0,"channel":null,"refused":"R002","at":"refused.blz:7"}
{"trace":"concurrency","op":"recv","task":0,"channel":null,"refused":"R002","at":"refused.blz:9"}'
[ "$(events err_refused.txt)" = "$REFUSED" ] || fail "the refused send and recv are not traced at the author's lines" "$(cat err_refused.txt)"
build refused
./refused.bin >/dev/null 2>err_refused_off.txt || fail "the untraced refused program exited non-zero" "$(cat err_refused_off.txt)"
[ -z "$(events err_refused_off.txt)" ] || fail "an untraced program wrote a refused record" "$(cat err_refused_off.txt)"

echo "trace concurrency: all five events and a refused op pinned"
