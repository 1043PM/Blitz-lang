#!/usr/bin/env bash
# A task that ends with an Error is reported, and a task that never runs is
# traced (#1541, #1554).
#
#   1. one line on stderr names the task, its `spawn` and the text, for every
#      form a task has, and the program goes on with its own exit code;
#   2. a cancelled task says nothing, and that is read off the reset of its own
#      arena and where the Error was made, never off its words; a text freed
#      before the task ended is said to be, and stops nothing;
#   3. a task that returns no Result keeps the wrapper it had;
#   4. the trace's `error` records are the tasks the report names;
#   5. `reset()` drops a task that has not started and the trace says which;
#      `destroy()` runs every one.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_task_error.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
build() {
    local name="$1" err; shift
    # (The lifetime model refuses the program: a task frees its Error's text, and tasks take the arena they are spawned on.
    # What the runtime then says is what is asked here.)
    err="$(BLITZ_ABLATE=L015,L018,L021 "$BLITZC" run "$name.blz" "$name.c" "$@" 2>&1)" || fail "blitzc rejected $name.blz" "$err"
    gcc $BLZ_CSEM -I "$REPO/lib" "$name.c" -o "$name.bin" -O0 -lm -lpthread -w 2>&1 || fail "gcc rejected $name.c"
}

cat > ends.blz <<'EOF2'
import "std/concurrency.blz"

enum Failure
    PlainFailed
    TypedFailed
    NoargsFailed
    GenFailed
    NeedsFailed
    ArenaCancelled
    OwnFailed
    Any
    LiteralFailed
end

fn plain(n: i64)
    if n > 0 return Error(Failure.PlainFailed, "plain failed") end
end
fn typed(n: i64) -> Result<i64>
    if n > 0 return Error(Failure.TypedFailed, "typed failed") end
    return Ok(1)
end
fn number(n: i64) -> i64
    return n
end
fn noargs() -> Result<void>
    return Error(Failure.NoargsFailed, "noargs failed")
end
generic fn gen<T>(x: T) -> Result<T>
    if x == x return Error(Failure.GenFailed, "gen failed") end
    return Ok(x)
end
fn needs(n: i64) -> Result<void>
    require n > 0
    return Error(Failure.NeedsFailed, "needs failed")
end
fn same_words() -> Result<void>
    return Error(Failure.ArenaCancelled, "arena_cancelled")
end
fn waits(ch: Channel<i64>, up: Channel<i64>, a: *Arena) -> Result<void> performs sync
    up.send(1)?
    const v: i64 = ch.recv(a)?
    println(v)
    return Ok()
end
fn own(up: Channel<i64>, a: *Arena) -> Result<void> performs sync
    up.send(1)?
    loop
        if a.checkCancelled().ok == false return Error(Failure.OwnFailed, "own failed") end
    end
end
fn words(up: Channel<i64>, a: *Arena) -> Result<void> performs sync
    up.send(1)?
    loop
        if a.checkCancelled().ok == false return Error(Failure.ArenaCancelled, "arena_cancelled") end
    end
end
fn yields(up: Channel<i64>, a: *Arena) -> Result<void> performs sync
    up.send(1)?
    loop
        a.checkCancelled()?
    end
end
fn sends(full: Channel<i64>, up: Channel<i64>) -> Result<void> performs sync
    up.send(1)?
    full.send(2)?
    return Ok()
end
// The channels of an arena being reset are retired just after it is marked, so
// 20 ms later a send on one is refused as retired.
fn retired(ch: Channel<i64>, up: Channel<i64>, a: *Arena) -> Result<void> performs sync, time
    up.send(1)?
    loop
        if a.checkCancelled().ok == false break end
    end
    Time.sleepMillis(20)
    ch.send(3)?
    return Ok()
end
fn late_spawn(up: Channel<i64>, a: *Arena) -> Result<void> performs sync
    up.send(1)?
    loop
        if a.checkCancelled().ok == false break end
    end
    spawn(a) noargs()
    return Ok()
end
struct Held
    r: Result<i64>
end
fn freed() -> Result<i64>
    mut s = Arena.new(256)
    const h: Held = Held { r: Error(Failure.Any, "he".concat(&s, "ld")) }
    s.destroy()
    return h.r
end

fn main() performs sync, time
    mut up: Channel<i64> = Channel.new(ambient, 8)
    mut a = Arena.new(64 * 1024)
    defer a.destroy()
    mut b = Arena.new(64 * 1024)
    defer b.destroy()
    spawn(&a) plain(1)
    spawn(&a) plain(0)
    spawn(&a) typed(1)
    spawn(&a) typed(0)
    spawn(&a) number(1)
    spawn(&a) noargs()
    spawn(&a) gen(2.5)
    spawn(&a) gen<i64>(4)
    spawn(&a) freed()
    spawn(&a) needs(1)
    spawn(&a) same_words()
    spawn(&a) fn()
        return Error(Failure.LiteralFailed, "literal failed")
    end
    spawn(&a) fn() -> Result<void>
        return Ok()
    end
    // The tasks of `b` are inside an op when it is reset, and so is one of `a`.
    mut ch: Channel<i64> = Channel.new(&b, 1)
    spawn(&b) waits(ch, up, &b)
    spawn(&b) own(up, &b)
    spawn(&a) waits(ch, up, &a)
    mut full: Channel<i64> = Channel.new(&b, 1)
    println(full.send(1).ok)
    spawn(&b) words(up, &b)
    spawn(&b) yields(up, &b)
    spawn(&b) sends(full, up)
    spawn(&b) retired(ch, up, &b)
    spawn(&b) late_spawn(up, &b)
    for i in 0 .. 8
        println(up.recv(ambient) ?? i)
    end
    b.reset()
    println("end")
end
EOF2
line() { grep -m1 -nF "$1" ends.blz | cut -d: -f1; }
WANT="$(sort <<EOF2
task \`plain\`, spawned at ends.blz:$(line 'plain(1)'), ended with an Error: plain failed
task \`typed\`, spawned at ends.blz:$(line 'typed(1)'), ended with an Error: typed failed
task \`noargs\`, spawned at ends.blz:$(line 'spawn(&a) noargs()'), ended with an Error: noargs failed
task \`gen\`, spawned at ends.blz:$(line 'gen(2.5)'), ended with an Error: gen failed
task \`gen\`, spawned at ends.blz:$(line 'gen<i64>(4)'), ended with an Error: gen failed
task \`freed\`, spawned at ends.blz:$(line 'spawn(&a) freed()'), ended with an Error whose text was freed before the task ended
task \`words\`, spawned at ends.blz:$(line 'words(up, &b)'), ended with an Error: arena_cancelled
task \`needs\`, spawned at ends.blz:$(line 'needs(1)'), ended with an Error: needs failed
task \`same_words\`, spawned at ends.blz:$(line 'spawn(&a) same_words()'), ended with an Error: arena_cancelled
task literal, spawned at ends.blz:$(line 'spawn(&a) fn()'), ended with an Error: literal failed
task \`own\`, spawned at ends.blz:$(line 'own(up, &b)'), ended with an Error: own failed
task \`waits\`, spawned at ends.blz:$(line 'waits(ch, up, &a)'), ended with an Error: 
EOF2
)"
# The last one's text is the runtime's, and which of its two depends on whether
# the reset or the receive came first.
text() { sed -E '/`waits`/s/(Error: ).*/\1/' "$1" | grep "ended with" | sort; }

# 1, 2. The report, and the exit code.
build ends
OUT="$(./ends.bin 2>ends.err)" || fail "a task's Error changed the exit code" "$(cat ends.err)"
[ "$OUT" = "$(printf 'true\n1\n1\n1\n1\n1\n1\n1\n1\nend')" ] || fail "a task's Error stopped the program" "$OUT"
# EVIDENCE(errors-task-end): a task's Error is reported and changes no exit code
[ "$(text ends.err)" = "$WANT" ] || fail "the tasks reported are not the ones that failed" "$(diff <(echo "$WANT") <(text ends.err))"

# 3. No Result, no test: the call alone.
grep -qw '__blitz_r' < <(sed -n '/^static void\* __blitz_spawn_wrap_number(/,/^}/p' ends.c) && fail "a task with no Result is asked for its Error"

# 4. The trace and the report name the same tasks.
build ends --trace=concurrency
./ends.bin >/dev/null 2>ends.err || fail "the traced program exited non-zero" "$(cat ends.err)"
[ "$(text ends.err)" = "$WANT" ] || fail "tracing changed the report" "$(diff <(echo "$WANT") <(text ends.err))"
TRACED="$(grep '^{' ends.err | jq -r 'select(.op == "error") | .at' | sort)"
SAID="$(grep 'ended with' ends.err | sed -E 's/.*spawned at ([^,]*),.*/\1/' | sort)"
[ "$TRACED" = "$SAID" ] || fail "the trace's error records are not the tasks reported" "$(diff <(echo "$SAID") <(echo "$TRACED"))"

# A spawn into an arena that is being reset makes no task, and is recorded where
# it is written.
LATE="$(grep '^{' ends.err | jq -r 'select(.op == "dropped" and .task == null) | "\(.by > 0) \(.at)"')"
[ "$LATE" = "true ends.blz:$(line 'spawn(a) noargs()')" ] || fail "a spawn into an arena being reset is not recorded" "$LATE"

# So does one whose thread cannot be made: a stack larger than the memory the
# process may have.
cat > nothread.blz <<'EOF2'
fn one()
    println("ran")
end

fn main() performs sync
    mut a = Arena.new(4096)
    defer a.destroy()
    spawn(&a) one()
    println("end")
end
EOF2
build nothread --trace=concurrency --task-stack-kb=1048576
OUT="$( (ulimit -v 700000; ./nothread.bin 2>nothread.err) )" || fail "a spawn with no thread stopped the program" "$(cat nothread.err)"
[ "$OUT" = end ] || fail "the task ran: the thread was made, and nothing was measured" "$OUT"
[ "$(grep '^{"trace' nothread.err | jq -r '"\(.op) \(.task) \(.at)"')" = "dropped null nothread.blz:$(grep -n 'spawn(&a)' nothread.blz | cut -d: -f1)" ] || fail "a spawn whose thread cannot be made is not recorded" "$(cat nothread.err)"

# 5. Two hundred tasks, and the free right after them. Each sends once, so each
# either sent or was dropped. How many had started is the scheduler's: the run is
# repeated until one was dropped.
for free in reset destroy; do
    cat > "$free.blz" <<EOF2
import "std/concurrency.blz"

fn one(ch: Channel<i64>) -> Result<void> performs sync
    ch.send(1)?
    return Ok()
end

fn main() performs sync
    mut ch: Channel<i64> = Channel.new(ambient, 200)
    mut a = Arena.new(64 * 1024)
    for i in 0 .. 200
        spawn(&a) one(ch)
    end
    a.$free()
    $([ "$free" = reset ] && echo "a.destroy()")
end
EOF2
    build "$free" --trace=concurrency
done
count() { grep '^{' "$2" | jq -r --arg op "$1" 'select(.op == $op) | .task' | sort -u | wc -l; }
dropped=0
for _ in $(seq 50); do
    ./reset.bin >/dev/null 2>reset.err || fail "the reset program exited non-zero" "$(tail -5 reset.err)"
    dropped=$(count dropped reset.err); sent=$(count send reset.err)
    [ $((dropped + sent)) = 200 ] || fail "of 200 tasks $sent sent and $dropped were dropped"
    [ "$dropped" -gt 0 ] && break
done
[ "$dropped" -gt 0 ] || fail "in 50 runs a reset dropped no task: nothing was measured"
AT="reset.blz:$(grep -n 'spawn(&a)' reset.blz | cut -d: -f1)"
[ "$(grep '^{' reset.err | jq -r 'select(.op == "dropped") | .at' | sort -u)" = "$AT" ] || fail "a dropped task does not name its spawn" "$(grep dropped reset.err | head -3)"
grep -q "ended with" reset.err && fail "a dropped task is reported as failed" "$(grep 'ended with' reset.err | head -3)"
for _ in 1 2 3; do
    ./destroy.bin >/dev/null 2>destroy.err || fail "the destroy program exited non-zero" "$(tail -5 destroy.err)"
    [ "$(count send destroy.err)" = 200 ] || fail "a destroy left a task unrun" "$(count send destroy.err) of 200 sent"
done

echo "task errors: reported in every form, silent when cancelled; reset drops and says so, destroy runs all"
