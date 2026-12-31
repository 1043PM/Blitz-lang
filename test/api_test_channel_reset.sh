#!/usr/bin/env bash
# What a reset does to the channels its arena owns.
#
#   * Every task blocked on one of them is woken with Error("arena_cancelled")
#     and the reset joins it — every waiter, at every point a channel op blocks.
#   * An op on one of them after the reset returns Error("R002: channel arena
#     was reset"), send and recv alike, for a scalar payload and a heap-carrying
#     one (whose per-slot slabs the reset has already freed) — whatever the
#     arena holds by then: a new channel allocated where the old one was, or
#     nothing at all where the chunk that held it was freed. The handle is a
#     generational key into the runtime's channel registry, not an address, so
#     a stale one is recognised without reading memory the reset recycled; and
#     a copy of the channel value — what a worker is passed — carries it.
#   * A task of ANOTHER arena blocked on one of them is woken too, and the
#     channel it waits in outlives the reset until it has left.
#   * A handle no Channel.new returned stops the program.
#
# Both were claimed by C harnesses in test/ (test_concurrency_cancel.c,
# test_concurrency_R002.c) that the runner never ran: they had stopped compiling
# against lib/preamble.h — blitz_spawn grew its `at` argument, Memory_create_arena
# was retired — and nothing noticed.
#
# The wake grid is waiter kind x channel kind, two waiters per cell. Two,
# because a reset that woke waiters with pthread_cond_signal would wake one and
# leave the other blocked — one waiter per cell cannot tell signal from
# broadcast. Each cell names the loop its waiters block in:
#
#   recv, buffered    recv_begin, count == 0
#   recv, rendezvous  recv_begin, the slot is empty
#   send, buffered    send_begin, count == capacity (main fills the one slot)
#   send, rendezvous  one sender in send_commit waiting for its taker, the other
#                     in send_begin waiting for the slot
#
# The defect it found: the rendezvous sender waiting for its taker was woken by
# the reset and returned Ok with the value still in the slot — delivered to
# nobody, while the code after its `?` ran as if the receiver had it.
#
# A waiter that is never woken is never joined, so the reset waits out the grace
# period and stops the program with R001: the grace period
# is 10 s, and every cell must finish well inside it.
#
# R001 itself — a task that reaches no check point —
# is pinned by api_test_trace_concurrency.sh; three tasks sending through one
# shared channel by test/test_spawn_all_run.blz.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_channel_reset.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

GRACE_MS=10000
LIMIT_MS=5000
# Past the grace period, so a waiter the reset never woke is reported as the
# R001 abort it causes; this catches an op that blocks with nothing left that
# could wake it (a recv after the reset that skipped its R002 check).
HANG_S=20

# build <name>: compile <name>.blz to ./<name>.bin.
build() {
    local name="$1" err
    err="$("$BLITZC" run "$name.blz" "$name.c" --task-grace-ms=$GRACE_MS 2>&1)" \
        || fail "blitzc rejected $name.blz" "$err"
    gcc $BLZ_CSEM -I "$REPO/lib" "$name.c" -o "$name.bin" -O0 -lm -lpthread -w 2>&1 \
        || fail "gcc rejected $name.c"
}

# execute <name> [args...]: run ./<name>.bin, setting OUT. It must return,
# report no R001, exit 0 and finish well inside the grace period.
execute() {
    local name="$1" t0 t1 ms rc
    shift
    t0=$(date +%s%N)
    OUT="$(timeout -k 2 "$HANG_S" ./"$name".bin "$@" 2>"$name.err")"
    rc=$?
    t1=$(date +%s%N)
    ms=$(( (t1 - t0) / 1000000 ))
    [ "$rc" -eq 124 ] && fail "$name $* never returned (killed after ${HANG_S} s)" "$(printf 'stdout:\n%s' "$OUT")"
    grep -qF '"R001"' "$name.err" && fail "$name $*: a waiter the reset should have woken was reported R001" "$(cat "$name.err")"
    [ "$rc" -eq 0 ] || fail "$name $* exited $rc" "$(printf 'stdout:\n%s\nstderr:\n%s' "$OUT" "$(cat "$name.err")")"
    [ "$ms" -lt "$LIMIT_MS" ] || fail "$name $* took ${ms} ms against a ${GRACE_MS} ms grace period — the reset waited for a waiter it never woke"
}

# run <name> <expected stdout> [args...]: execute it; stdout must be exactly that.
run() {
    local name="$1" want="$2"
    shift 2
    execute "$name" "$@"
    [ "$OUT" = "$want" ] || fail "$name $* printed the wrong output" "$(printf 'expected:\n%s\ngot:\n%s' "$want" "$OUT")"
}

# ── every blocked waiter is woken, and joined ────────────────────────────────
# Each waiter signals on `started` (a channel of a second arena, which the reset
# does not touch) and then blocks. Main takes both signals and gives the waiters
# 100 ms to reach their wait before it resets. A waiter the reset reaches before
# it has blocked finds the channel already invalidated and returns R002 — right,
# but not the wake path the cell is for, and a loaded suite can deschedule a
# waiter past its head start. Such an attempt is repeated, three at most; every
# other outcome — a value, an Ok, R001, a hang — fails the cell at once.
cat > wake.blz <<'EOF'
import "std/concurrency.blz"
import "std/os.blz"

fn receiver(started: Channel<i64>, ch: Channel<i64>) -> Result<void> performs sync
    mut w = Arena.new(1024)
    defer w.destroy()
    started.send(1)?
    const r: Result<i64> = ch.recv(&w)
    match r
        case Ok(v) => println("recv returned a value")
        case Error(msg) => println(msg)
    end
    return Ok()
end

fn sender(started: Channel<i64>, ch: Channel<i64>) -> Result<void> performs sync
    started.send(1)?
    const r: Result<void> = ch.send(2)
    match r
        case Ok => println("send returned Ok")
        case Error(msg) => println(msg)
    end
    return Ok()
end

fn cell(waiter: string, capacity: i64) -> Result<void> performs sync, time
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    mut side = Arena.new(1024)
    defer side.destroy()
    mut started: Channel<i64> = Channel.new(&side, 2)
    mut ch: Channel<i64> = Channel.new(&arena, capacity)
    if waiter.eq("send")
        if capacity > 0
            ch.send(1)?
        end
        spawn(arena) sender(started, ch)
        spawn(arena) sender(started, ch)
    else
        spawn(arena) receiver(started, ch)
        spawn(arena) receiver(started, ch)
    end
    const a: i64 = started.recv(&side)?
    const b: i64 = started.recv(&side)?
    Time.sleepMillis(100)
    arena.reset()
    println("reset returned")
    return Ok()
end

fn main() performs sync, time
    mut args = Arena.new(1024)
    defer args.destroy()
    const capacity: i64 = OS.getArg(&args, 2).toInt() ?? -1
    cell(OS.getArg(&args, 1), capacity)?
end
EOF
build wake
WOKEN="$(printf 'arena_cancelled\narena_cancelled\nreset returned')"
for waiter in recv send; do
    for capacity in 1 0; do
        for attempt in 1 2 3; do
            execute wake "$waiter" "$capacity"
            [ "$OUT" = "$WOKEN" ] && break
            # Not yet blocked: each waiter line is arena_cancelled or R002.
            grep -qvxE 'arena_cancelled|R002: channel arena was reset|reset returned' <<< "$OUT" \
                && fail "wake $waiter $capacity printed the wrong output" "$(printf 'expected:\n%s\ngot:\n%s' "$WOKEN" "$OUT")"
            [ "$attempt" -lt 3 ] || fail "wake $waiter $capacity: in three attempts the reset never found both waiters blocked" "$OUT"
        done
    done
done

# ── an op after the reset is R002 ────────────────────────────────────────────
# Nothing allocates into `arena` between the reset and the ops, so the channel
# the handle names is still the one the reset invalidated.
cat > after.blz <<'EOF'
import "std/concurrency.blz"

fn report_send(r: Result<void>)
    match r
        case Ok => println("send after reset: Ok")
        case Error(msg) => println(msg)
    end
end

fn main() performs sync
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    mut out = Arena.new(1024)
    defer out.destroy()
    mut ns: Channel<i64> = Channel.new(&arena, 4)
    mut ss: Channel<string> = Channel.new(&arena, 4)
    ns.send(7)?
    ss.send("seven")?
    println(ns.recv(&out)?)
    println(ss.recv(&out)?)
    arena.reset()
    report_send(ns.send(8))
    report_send(ss.send("eight"))
    const rn: Result<i64> = ns.recv(&out)
    match rn
        case Ok(v) => println("recv after reset: a value")
        case Error(msg) => println(msg)
    end
    const rs: Result<string> = ss.recv(&out)
    match rs
        case Ok(v) => println("recv after reset: a value")
        case Error(msg) => println(msg)
    end
end
EOF
build after
R002="R002: channel arena was reset"
run after "$(printf '7\nseven\n%s\n%s\n%s\n%s' "$R002" "$R002" "$R002" "$R002")"

# The reset recycles the arena, and the next allocation takes the memory the old
# channel was in. A handle that was the channel's ADDRESS then names the new
# channel: the stale send landed in `fresh` and the stale recv took fresh's
# value — a logical use-after-free, the shape a PoolKey had before its poolId.
# The copies taken before the reset are what a worker holds: the channel as it
# was passed to it.
cat > realloc.blz <<'EOF'
import "std/concurrency.blz"

fn report_send(r: Result<void>)
    match r
        case Ok => println("send on the stale handle: Ok")
        case Error(msg) => println(msg)
    end
end

fn main() performs sync
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    mut out = Arena.new(1024)
    defer out.destroy()
    mut ns: Channel<i64> = Channel.new(&arena, 4)
    mut ss: Channel<string> = Channel.new(&arena, 4)
    mut rn: Channel<i64> = ns
    mut rs: Channel<string> = ss
    arena.reset()
    mut fresh_n: Channel<i64> = Channel.new(&arena, 4)
    mut fresh_s: Channel<string> = Channel.new(&arena, 4)
    fresh_n.send(5)?
    fresh_s.send("five")?
    report_send(ns.send(99))
    report_send(ss.send("ninety-nine"))
    const gn: Result<i64> = rn.recv(&out)
    match gn
        case Ok(v) => println(f"recv on the stale handle: {v}")
        case Error(msg) => println(msg)
    end
    const gs: Result<string> = rs.recv(&out)
    match gs
        case Ok(v) => println(f"recv on the stale handle: {v}")
        case Error(msg) => println(msg)
    end
    println(fresh_n.recv(&out)?)
    println(fresh_s.recv(&out)?)
end
EOF
build realloc
run realloc "$(printf '%s\n%s\n%s\n%s\n5\nfive' "$R002" "$R002" "$R002" "$R002")"

# The channel lives in a chunk the reset FREES: the filler takes all but 16
# bytes of the first chunk, so the channel is allocated in a second one. Every
# chunk is 200 KB — above glibc's mmap threshold — so the free unmaps it, and a
# handle that was the channel's address reads unmapped memory (SIGSEGV).
cat > chunk.blz <<'EOF'
import "std/concurrency.blz"

fn main() performs sync
    mut arena = Arena.new(200 * 1024)
    defer arena.destroy()
    mut out = Arena.new(1024)
    defer out.destroy()
    mut filler: Vec<i64> = Vec.new(&arena, 25598)
    filler.push(1)
    mut stale: Channel<i64> = Channel.new(&arena, 4)
    stale.send(1)?
    arena.reset()
    const s: Result<void> = stale.send(2)
    match s
        case Ok => println("send on the stale handle: Ok")
        case Error(msg) => println(msg)
    end
    const r: Result<i64> = stale.recv(&out)
    match r
        case Ok(v) => println(f"recv on the stale handle: {v}")
        case Error(msg) => println(msg)
    end
end
EOF
build chunk
run chunk "$(printf '%s\n%s' "$R002" "$R002")"

# ── a waiter of another arena is woken, and its channel outlives the reset ──
# The waiter is a task of `side`, so the reset of `arena` does not join it: it
# wakes on its own time, possibly after the reset returned and main allocated
# into `arena` again. It must see the cancellation, not wait on in the belief
# the reset is over, and the channel it is inside must still be there.
cat > foreign.blz <<'EOF'
import "std/concurrency.blz"

fn waiter(started: Channel<i64>, done: Channel<i64>, ch: Channel<i64>) -> Result<void> performs sync
    mut w = Arena.new(1024)
    defer w.destroy()
    started.send(1)?
    const r: Result<i64> = ch.recv(&w)
    match r
        case Ok(v) => println("recv returned a value")
        case Error(msg) => println(msg)
    end
    done.send(1)?
    return Ok()
end

fn main() performs sync, time
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    mut side = Arena.new(64 * 1024)
    defer side.destroy()
    mut started: Channel<i64> = Channel.new(&side, 1)
    mut done: Channel<i64> = Channel.new(&side, 1)
    mut ch: Channel<i64> = Channel.new(&arena, 1)
    spawn(side) waiter(started, done, ch)
    const a: i64 = started.recv(&side)?
    Time.sleepMillis(100)
    arena.reset()
    mut fresh: Channel<i64> = Channel.new(&arena, 1)
    fresh.send(3)?
    const b: i64 = done.recv(&side)?
    println(fresh.recv(&side)?)
end
EOF
build foreign
for attempt in 1 2 3; do
    execute foreign
    [ "$OUT" = "$(printf 'arena_cancelled\n3')" ] && break
    [ "$OUT" = "$(printf '%s\n3' "$R002")" ] \
        || fail "foreign printed the wrong output" "$(printf 'expected:\narena_cancelled\n3\ngot:\n%s' "$OUT")"
    [ "$attempt" -lt 3 ] || fail "foreign: in three attempts the reset never found the waiter blocked" "$OUT"
done

# ── a handle no Channel.new returned stops the program ───────────────────────
# There is no channel for it to be an Error about: a zero handle is a Channel
# that was never made, which is a defect of the program, not an outcome. A
# program cannot write one (`Channel<i64> { handle: 0 }` is E_READONLY_FIELD);
# the one it can hold is the zero value of a field a literal left out.
cat > literal.blz <<'EOF'
import "std/concurrency.blz"

fn main() performs sync
    mut z: Channel<i64> = Channel<i64> { handle: 0 }
    _ = z.send(1)
end
EOF
err="$("$BLITZC" run literal.blz literal.c 2>&1)" && fail "a channel literal compiled"
grep -qF 'E_READONLY_FIELD: `Channel<i64> { … }` builds a `Channel` by writing its fields' <<< "$err" \
    || fail "a channel literal is not E_READONLY_FIELD" "$err"

cat > forged.blz <<'EOF'
import "std/concurrency.blz"

struct Mailbox
    inbox: Channel<i64>
    owner: i64
end

fn main() performs sync
    mut m: Mailbox = Mailbox { owner: 1 }
    _ = m.inbox.send(1)
    println("the send returned")
end
EOF
build forged
OUT="$(timeout -k 2 "$HANG_S" ./forged.bin 2>forged.err)"
rc=$?
[ "$rc" -eq 1 ] || fail "forged exited $rc, not 1" "$(printf 'stdout:\n%s\nstderr:\n%s' "$OUT" "$(cat forged.err)")"
[ -z "$OUT" ] || fail "forged: the op on a handle no Channel.new returned came back" "$OUT"
grep -qF 'channel: handle 0 names no channel' forged.err \
    || fail "forged: the stop does not name the handle" "$(cat forged.err)"

echo "channel reset: every blocked waiter woken, every later op R002"
