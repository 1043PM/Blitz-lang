#!/usr/bin/env bash
# What docs/ai/MEMORY.md says of the run ("What the run checks") and of the grace period, in the two builds a program is
# run in: `blz run` (as `blz test`) and `--release`. The compiler refuses the programs of the table, so its lifetime
# family is ablated here. What it says of them is in test/test_memory_page.blz.
#
# A row is the page's row: the answer in each build, `stops` (exit 1, a message that names the line marked `// here`) or
# `runs` (exit 0, and `ran` is printed after the use).
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
export LC_ALL=C
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_memory_page.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -8 <<< "$2"; FAILS=$((FAILS + 1)); }
ABLATE="L015,L018,L021,L001,L004,L019,L020"
STRING='lives in arena memory that was reset or destroyed after the string was made'
POINTER='points into arena memory that was reset or destroyed after it was made'

# program <name>: the body on stdin, in a main that prints `ran` at its end.
program() {
    {
        printf 'struct Node\n    v: i64\nend\n\nfn main()\n    mut a = Arena.new(1024)\n'
        sed 's/^/    /'
        printf '    println("ran")\nend\n'
    } > "$TMP/$1.blz"
}

# answers <name> <build> <stops|runs> [words of the stop]
answers() {
    local name="$1" build="$2" want="$3" words="${4:-}" flag="" line rc
    [ "$build" = release ] && flag=--release
    line="$(grep -n '// here' "$TMP/$name.blz" | cut -d: -f1)"
    (cd "$TMP" && BLITZ_ABLATE="$ABLATE" "$REPO/blitz.sh" run "$name.blz" $flag < /dev/null > out 2> err); rc=$?
    if [ "$want" = stops ]; then
        # EVIDENCE(memory-stop-line): the program's own line is in the stop, under std's when the read is in std
        { [ "$rc" = 1 ] && grep -qF "$words" "$TMP/err" && grep -qE "$name\.blz:$line( |\$|,)" "$TMP/err" && ! grep -qx ran "$TMP/out"; } \
            || fail "$name ($build): no stop at $name.blz:$line that says '$words' (exit $rc)" "$(cat "$TMP/err" "$TMP/out")"
    else
        { [ "$rc" = 0 ] && grep -qx ran "$TMP/out"; } \
            || fail "$name ($build): it doesn't run to its end (exit $rc)" "$(cat "$TMP/err" "$TMP/out")"
    fi
}

program string_reset <<'B'
const s: string = "x".concat(&a, "y")
a.reset()
println(s)                          // here
B
program string_destroy <<'B'
const s: string = "x".concat(&a, "y")
a.destroy()
println(s)                          // here
B
program struct_reset <<'B'
const n: *Node = Node.alloc(&a)
a.reset()
println(n.v)                        // here
B
program vec_reset <<'B'
mut v: Vec<i64> = Vec.new(&a, 4)
v.push(7)
a.reset()
println(v[0])                       // here
B
program map_reset <<'B'
mut m: HashMap<i64, i64> = HashMap.new(&a, 4)
m.insert(1, 7)
a.reset()
println(m.get(1) ?? 0)              // here
B
program bytes_reset <<'B'
const p: *u8 = a.allocBytes(16)
const q: *u8 = a.tryAllocBytes(16)
a.reset()
println(*p + *q)
B
program dead_allocates <<'B'
a.destroy()
const s: string = "x".concat(&a, "y")  // here
B
program dead_resets <<'B'
a.destroy()
a.reset()                           // here
B
program dead_twice <<'B'
a.destroy()
a.destroy()                         // here
B
program moved <<'B'
mut b: Arena = a                    // here
const n: *Node = Node.alloc(&a)
B
program over_the_cap <<'B'
a.setGrowthCap(4096)
a.setOomPolicy(1)
println("0123456789".repeat(&a, 1000).length)  // here
a.reset()
B

for build in checked release; do
    # EVIDENCE(memory-unobserved): the stop comes at the reset, before `ran` is printed
    answers over_the_cap "$build" stops "and the program never observed it"
    # EVIDENCE(memory-stale-string): the read stops in both builds, at its line
    answers string_reset "$build" stops "$STRING"
    answers string_destroy "$build" stops "$STRING"
    # EVIDENCE(memory-stale-bytes): both kinds of bytes are read after the reset, in both builds
    answers bytes_reset "$build" runs
    # EVIDENCE(memory-dead-stop): an allocation, a reset and a second destroy, in both builds
    answers dead_allocates "$build" stops "which was destroyed at"
    answers dead_resets "$build" stops "which was destroyed at"
    answers dead_twice "$build" stops "which was destroyed at"
done
# EVIDENCE(memory-stale-pointer): a struct, a Vec and a HashMap stop in `blz run` and run on with --release
for name in struct_reset vec_reset map_reset; do
    answers "$name" checked stops "$POINTER"
    answers "$name" release runs
done
# EVIDENCE(memory-moved-stop): the use stops in `blz run`, naming the move, and runs on with --release
answers moved checked stops "which moved out of it at"
answers moved release runs

# ── The grace period ──────────────────────────────────────────────────────────
# A task waits for a value that nobody sends. The destroy waits the period, then cancels: `recv` answers an Error, and
# the task ends. Main prints what the task saw, and the milliseconds the destroy took.
cat > "$TMP/grace.blz" <<'B'
import "std/concurrency.blz"

fn waits(started: Channel<i64>, seen: Channel<i64>, never: Channel<i64>) -> Result<void> performs sync
    mut own = Arena.new(64)
    defer own.destroy()
    started.send(1)?
    const got: Result<i64> = never.recv(&own)
    if not got.ok
        seen.send(1)?
    end
    return Ok()
end

fn main() performs sync, time
    mut started: Channel<i64> = Channel.new(ambient, 1)
    mut seen: Channel<i64> = Channel.new(ambient, 2)
    mut a = Arena.new(65536)
    mut never: Channel<i64> = Channel.new(&a, 1)
    spawn(&a) waits(started, seen, never)
    const s: i64 = started.recv(ambient) ?? 0
    const from: i64 = Time.monotonicMillis()
    a.destroy()
    const took: i64 = Time.monotonicMillis() - from
    _ = seen.send(-1)
    println(seen.recv(ambient)?)
    println(took)
end
B
# grace <ms> [flag]: the destroy takes at least the period, and well under another second.
grace() {
    local want="$1"; shift
    local out; out="$(cd "$TMP" && "$REPO/blitz.sh" run grace.blz "$@" 2>&1)" || { fail "grace $*: exit $?" "$out"; return; }
    local took; took="$(tail -1 <<< "$out")"
    # EVIDENCE(memory-grace): 5 seconds with no flag, the flag's number with it, and then the recv answers an Error
    { [ "$(head -1 <<< "$out")" = 1 ] && [ "$took" -ge "$want" ] && [ "$took" -lt $((want + 3000)) ]; } \
        || fail "grace $*: the destroy took $took ms, the period is $want ms" "$out"
}
grace 5000
grace 300 --task-grace-ms=300

# A task that works on: it is cancelled when the period ends, not before, and sees it where it asks.
# asks <ms of work>: it asks every 20 ms. never asks: one sleep of so many ms.
polls() {
    cat > "$TMP/$1.blz" <<B
import "std/concurrency.blz"

fn work(a: *Arena, saw: Channel<i64>) -> Result<void> performs sync, time
    const from: i64 = Time.monotonicMillis()
    loop
        $2
        if Time.monotonicMillis() - from > $3
            saw.send(0)?
            return Ok()
        end
    end
end

fn main() performs sync, time
    mut saw: Channel<i64> = Channel.new(ambient, 2)
    mut a = Arena.new(65536)
    spawn(&a) work(&a, saw)
    const from: i64 = Time.monotonicMillis()
    a.destroy()
    const took: i64 = Time.monotonicMillis() - from
    _ = saw.send(-1)                    // for a task that never ran: a recv alone would wait for ever
    println(saw.recv(ambient) ?? -1)
    println(took)
end
B
    OUT="$(cd "$TMP" && "$REPO/blitz.sh" run "$1.blz" --task-grace-ms="$4" 2>&1)"; RC=$?
}
ASK='Time.sleepMillis(20)
        if not a.checkCancelled().ok
            saw.send(1)?
            return Ok()
        end'
# EVIDENCE(memory-destroy-waits): 10 s of work is cancelled when the period of 600 ms ends, and not before
polls cancelled "$ASK" 10000 600
{ [ "$RC" = 0 ] && [ "$(head -1 <<< "$OUT")" = 1 ] && [ "$(tail -1 <<< "$OUT")" -ge 550 ] && [ "$(tail -1 <<< "$OUT")" -lt 5000 ]; } \
    || fail "10 s of work, a period of 600 ms: no cancel at its end (exit $RC)" "$OUT"
# EVIDENCE(memory-destroy-waits): 300 ms of work in a period of 5 s ends with no cancel
polls ended "$ASK" 300 5000
{ [ "$RC" = 0 ] && [ "$(head -1 <<< "$OUT")" = 0 ] && [ "$(tail -1 <<< "$OUT")" -lt 4000 ]; } \
    || fail "300 ms of work, a period of 5 s: it was cancelled, or the destroy waited on (exit $RC)" "$OUT"
# EVIDENCE(memory-r001): a sleep of 1 s that outlives the period but not the second one runs on; one of 6 s stops the program
polls late 'Time.sleepMillis(1000)' 900 800
{ [ "$RC" = 0 ] && [ "$(head -1 <<< "$OUT")" = 0 ]; } || fail "a task that ends in the second period stopped the program (exit $RC)" "$OUT"
polls overdue 'Time.sleepMillis(6000)' 100 400
{ [ "$RC" = 1 ] && grep -qF '"error":"R001"' <<< "$OUT"; } || fail "a task that runs past both periods didn't stop the program (exit $RC)" "$OUT"

# grace.blz with the channel in another arena than the task's: its `recv` isn't woken.
sed 's/Channel.new(&a, 1)/Channel.new(ambient, 1)/' "$TMP/grace.blz" > "$TMP/elsewhere.blz"
out="$(cd "$TMP" && "$REPO/blitz.sh" run elsewhere.blz --task-grace-ms=300 2>&1)"; rc=$?
# EVIDENCE(memory-cancel-channel): the wait on another arena's channel lasts to the stop
{ [ "$rc" = 1 ] && grep -qF '"error":"R001"' <<< "$out"; } \
    || fail "a task that waits on another arena's channel ended without R001 (exit $rc)" "$out"

[ "$FAILS" -eq 0 ] || { echo "$FAILS failure(s)"; exit 1; }
echo "OK: the page's table of stops in both builds, and the grace period"
