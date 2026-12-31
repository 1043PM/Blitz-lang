#!/usr/bin/env bash
# A task that stops where a reset asks it to is joined, promptly, with its
# defers run — whichever check point it stopped at and whichever form spawned it.
#
# A reset reaches a task body as Error("arena_cancelled") from send, recv or
# Arena.checkCancelled; the body hands it up with `?`, returns to the spawn trampoline —
# the one place a task is marked done — and the reset joins it.
#
# The two defects this pins:
#   * Arena.checkCancelled ended the thread with pthread_exit. The trampoline never marked
#     the task done, so the reset waited out the WHOLE grace period, printed
#     R001 task_did_not_terminate and stopped the program — against a task that stopped exactly where it was asked to.
#     The body's defers were skipped too.
#   * `?` inside a spawn FUNCTION LITERAL took main()'s lowering, because the
#     literal's body was emitted inline in the void* trampoline where no Result
#     type is recorded: a cancelled send/recv there ended the whole PROCESS with
#     "Fatal error propagating to main: arena_cancelled", exit 1.
#
# The grace period is 10 s throughout, and every program here must finish well
# inside it: a regression either aborts with R001 or shows up as the elapsed time.
#
# A task that does not come back at all stops the program with R001 at the
# reset; api_test_trace_concurrency.sh pins it.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_task_cancel.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

GRACE_MS=10000
# Generous against a loaded machine, and still half the grace period: the fixed
# runtime joins these tasks in milliseconds.
LIMIT_MS=5000

# build <name> [blitzc flags...]: compile <name>.blz to ./<name>.bin.
build() {
    local name="$1"; shift
    local err
    # (A task that yields on the arena it is spawned on is not judged, L021: #1861. Here it is run.)
    err="$(BLITZ_ABLATE=L015,L018,L021 "$BLITZC" run "$name.blz" "$name.c" --task-grace-ms=$GRACE_MS "$@" 2>&1)" \
        || fail "blitzc rejected $name.blz" "$err"
    gcc $BLZ_CSEM -I "$REPO/lib" "$name.c" -o "$name.bin" -O0 -lm -lpthread -w 2>&1 \
        || fail "gcc rejected $name.c"
}

# run <name> <expected stdout>: run ./<name>.bin; it must exit 0, print exactly
# the expected stdout, report no R001 and finish well inside the grace period.
run() {
    local name="$1" want="$2" t0 t1 ms out
    t0=$(date +%s%N)
    out="$(./"$name".bin 2>"$name.err")"
    local rc=$?
    t1=$(date +%s%N)
    ms=$(( (t1 - t0) / 1000000 ))
    grep -qF '"R001"' "$name.err" && fail "$name: a task that stopped at a check point was reported R001" "$(cat "$name.err")"
    [ "$rc" -eq 0 ] || fail "$name exited $rc" "$(printf 'stdout:\n%s\nstderr:\n%s' "$out" "$(cat "$name.err")")"
    [ "$out" = "$want" ] || fail "$name printed the wrong output" "$(printf 'expected:\n%s\ngot:\n%s' "$want" "$out")"
    [ "$ms" -lt "$LIMIT_MS" ] || fail "$name took ${ms} ms against a ${GRACE_MS} ms grace period — the reset waited for a task that had stopped"
}

# ── Arena.checkCancelled in a spawn literal: the reported repro ───────────────────────
# `arena.checkCancelled()?` in main first: on a live arena the check point is Ok.
cat > yield_lit.blz <<'EOF'
import "std/concurrency.blz"

fn spin(a: *Arena) performs sync
    spawn(a) fn()
        loop
            a.checkCancelled()?
        end
    end
end

fn main() performs sync, time
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    arena.checkCancelled()?
    spin(&arena)
    Time.sleepMillis(20)
    arena.reset()
    println("reset returned")
end
EOF
build yield_lit
run yield_lit "reset returned"

# The same program traced: the yielded task is cancelled, then JOINED — before
# the fix it had no join (the trampoline never ran), only the R001 abort.
build yield_lit --trace=concurrency
./yield_lit.bin >/dev/null 2>yield_trace.err || fail "the traced yield program exited non-zero" "$(cat yield_trace.err)"
WANT='{"trace":"concurrency","op":"spawn","task":1,"by":0,"at":"yield_lit.blz:4"}
{"trace":"concurrency","op":"cancel","task":1,"by":0}
{"trace":"concurrency","op":"join","task":1,"by":0}'
GOT="$(grep -F '"trace":"concurrency"' yield_trace.err || true)"
[ "$GOT" = "$WANT" ] || fail "the yielded task was not cancelled and then joined" "$(printf 'expected:\n%s\ngot:\n%s' "$WANT" "$GOT")"

# ── the body's defers run on the cancellation exit ───────────────────────────
# `?` is an ordinary return, so the defer fires before the task is marked done,
# and therefore before the reset that joins it returns. The task signals that
# it is inside its body first, so the defer has registered when the reset lands
# (a task the reset finds not yet started skips its body entirely).
cat > yield_defer.blz <<'EOF'
import "std/concurrency.blz"

fn spin(a: *Arena, handle: Channel<i64>) performs sync
    spawn(a) fn()
        defer println("task cleanup")
        mut started: Channel<i64> = handle
        started.send(1)?
        loop
            a.checkCancelled()?
        end
    end
end

fn main() performs sync
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    mut started: Channel<i64> = Channel.new(&arena, 1)
    spin(&arena, started)
    const s: i64 = started.recv(&arena)?
    arena.reset()
    println("reset returned")
end
EOF
build yield_defer
run yield_defer "$(printf 'task cleanup\nreset returned')"

# ── a named worker, the check point one call deeper ──────────────────────────
# The cancellation climbs through `crunch` and `worker` by `?`, running
# worker's defer on the way out.
cat > yield_named.blz <<'EOF'
import "std/concurrency.blz"

fn crunch(a: *Arena) -> Result<void> performs sync
    loop
        a.checkCancelled()?
    end
end

fn worker(a: *Arena, started: Channel<i64>) -> Result<void> performs sync
    defer println("worker cleanup")
    started.send(1)?
    crunch(a)?
    return Ok()
end

fn launch(a: *Arena, started: Channel<i64>) performs sync
    spawn(a) worker(a, started)
end

fn main() performs sync
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    mut started: Channel<i64> = Channel.new(&arena, 1)
    launch(&arena, started)
    const s: i64 = started.recv(&arena)?
    arena.reset()
    println("reset returned")
end
EOF
build yield_named
run yield_named "$(printf 'worker cleanup\nreset returned')"

# ── a cancelled recv in a spawn literal ends the TASK, not the program ───────
# The waiter blocks on a channel nothing sends to; the reset wakes it with
# Error("arena_cancelled"), which its `?` hands up. Before the fix that `?`
# printed "Fatal error propagating to main" and exited the process with 1.
cat > recv_lit.blz <<'EOF'
import "std/concurrency.blz"

fn wait_on(a: *Arena, started_h: Channel<i64>, idle_h: Channel<i64>) performs sync
    spawn(a) fn()
        mut w = Arena.new(1024)
        defer w.destroy()
        defer println("waiter cleanup")
        mut started: Channel<i64> = started_h
        mut idle: Channel<i64> = idle_h
        started.send(1)?
        const v: i64 = idle.recv(&w)?
        println(v)
    end
end

fn main() performs sync
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    mut started: Channel<i64> = Channel.new(&arena, 1)
    mut idle: Channel<i64> = Channel.new(&arena, 1)
    wait_on(&arena, started, idle)
    const s: i64 = started.recv(&arena)?
    arena.reset()
    println("reset returned")
end
EOF
build recv_lit
run recv_lit "$(printf 'waiter cleanup\nreset returned')"

# ── control: the literal's own `return` and fall-through still end the task ──
cat > lit_return.blz <<'EOF'
fn go(a: *Arena, n: i64) performs sync
    spawn(a) fn()
        defer println("done")
        if n > 5
            return
        end
        println("body")
    end
end

// Destroy awaits the task, so the two runs cannot interleave.
fn run_one(n: i64) performs sync
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    go(&arena, n)
end

fn main() performs sync
    run_one(1)
    run_one(9)
end
EOF
build lit_return
run lit_return "$(printf 'body\ndone\ndone')"

echo "task cancel exit: yield, recv, literal and named bodies all joined"
