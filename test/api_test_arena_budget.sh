#!/usr/bin/env bash
# A growth cap is never crossed in silence (R70 R3, D1), read through
# what the author sees: the launcher's stderr and status, a `blz test` child's
# FAILED line, and the trace file's stop record.
#
# Rows (each stop beside its control):
#   1. an unobserved crossing stops at the destroy with the report — where the
#      arena was made, its cap, what it reached — and, beneath it, the chain of
#      the allocation that crossed it; the same program reading
#      `arena.overflowed()` runs to the end, saying nothing;
#   2. a refusal a bare call drops stops the same way, its chain naming the
#      bare call; handled, it is a value;
#   3. under OomPolicy.Abort (the default) the crossing stops at the allocation;
#   4. any other stop names the unobserved budget too, ahead of its own report
#      and chain: an overflow, and a signal;
#   5. an arena no reset or destroy reached is named as the process exits,
#      which then exits 1;
#   6. in a `blz test` child the report is the test's FAILED line, and the
#      trace file's stop record carries it, last;
#   7. a binary run without the driver prints the report, with no chain.
# The values (observed / never crossed) and the `stops` forms are
# test/test_arena_budget.blz.
#
# Needs the api_test shape: every case is a program that STOPS.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
command -v jq >/dev/null || fail "jq is required to read the trace file"

# The chain is Linux, Windows and macOS with a namer (blz_stop_chain_platform):
# where it is not built, the rows that read it
# check the report alone.
. "$REPO/tools/stop_chain.sh"
HAS_CHAIN=true
blz_stop_chain_platform || HAS_CHAIN=false

cd "$TMP" || fail "cannot cd to the scratch directory"
# run <name> [flags]: stdout in $name.out, stderr in $name.err, status in RC.
run() {
    local name="$1"; shift
    RC=0
    "$REPO/blitz.sh" run "$name.blz" "$@" > "$name.out" 2> "$name.err" || RC=$?
}
# stderr_is <name> <line>...: the whole of stderr is these lines — or, where no
# chain is built, the lines that are not the chain's.
stderr_is() {
    local name="$1"; shift
    if $HAS_CHAIN; then
        printf '%s\n' "$@" > "$name.want"
    else
        printf '%s\n' "$@" | grep -v '^  ' > "$name.want"
    fi
    diff "$name.want" "$name.err" > "$name.diff" 2>&1 || fail "$name: stderr is not the report expected" "$(cat "$name.diff")"
}
TAIL="and the program never observed it — read arena.overflowed() before the arena is reset or destroyed"

# The allocations are the program's own (`arena_alloc`, 2048 bytes past a
# 1024-byte first chunk), so the bytes in use are exact: 2048·k — a cap counts
# what was allocated, and the first chunk holds none of it.
# ── 1. unobserved: stop; observed: a value ──────────────────────────────────
cat > mark.blz <<'BLZ'
fn grow(a: *Arena, n: i64)
    for i in 0 .. n
        const p: *u8 = a.allocBytes(2048)
    end
end

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    a.setGrowthCap(4096)
    a.setOomPolicy(1)
    grow(&a, 4)
    println("done")
end
BLZ
run mark
[ "$RC" -eq 1 ] || fail "an unobserved crossing exited $RC, expected the stop's 1" "$(cat mark.err)"
[ "$(cat mark.out)" = "done" ] || fail "what the program printed before the stop is lost: [$(cat mark.out)]"
stderr_is mark \
    "budget: the arena made at mark.blz:8 crossed its growth cap of 4096 bytes and reached 8192 bytes in use, $TAIL" \
    "  crossed by the allocation in grow at mark.blz:3" \
    "  called from main at mark.blz:12"

sed 's/    println("done")/    println(a.overflowed())/' mark.blz > read.blz
run read
[ "$RC" -eq 0 ] || fail "a crossing read through overflowed() stopped ($RC)" "$(cat read.err)"
[ "$(cat read.out)" = "true" ] || fail "overflowed() did not report the crossing: [$(cat read.out)]"
[ ! -s read.err ] || fail "an observed crossing printed a report" "$(cat read.err)"

# ── 2. a refusal dropped by a bare call: stop; handled: a value ──────────────
cat > drop.blz <<'BLZ'
fn fill(v: *Vec<i64>, n: i64)
    for i in 0 .. n
        v.push(i)
    end
end

fn main()
    mut a = Arena.new(256)
    defer a.destroy()
    a.setGrowthCap(256)
    a.setOomPolicy(1)
    mut v: Vec<i64> = Vec.new(&a, 4)
    fill(&v, 400)
    println(v.length)
end
BLZ
run drop
[ "$RC" -eq 1 ] || fail "a dropped refusal exited $RC, expected the stop's 1" "$(cat drop.err)"
stderr_is drop \
    "budget: the arena made at drop.blz:8 crossed its growth cap of 256 bytes and reached 256 bytes in use, $TAIL" \
    "  its refusal dropped by the bare call in fill at drop.blz:3" \
    "  called from main at drop.blz:13"

# The same drop in a generic body, through a receiver typed by its parameter:
# the call's type is the instance's (a dependent type the instance binds), so
# its bare statement drops the refusal exactly as the concrete one does.
cat > gdrop.blz <<'BLZ'
struct Bag
    v: Vec<i64>
end

fn Bag_add(b: *Bag, i: i64) -> Result<void>
    b.v.push(i)?
    return Ok()
end

generic fn fill<T>(b: *T, n: i64)
    for i in 0 .. n
        b.add(i)
    end
end

fn main()
    mut a = Arena.new(256)
    defer a.destroy()
    a.setGrowthCap(256)
    a.setOomPolicy(1)
    mut b: Bag = Bag { v: Vec.new(&a, 4) }
    fill<Bag>(&b, 400)
    println(b.v.length)
end
BLZ
run gdrop
[ "$RC" -eq 1 ] || fail "a refusal dropped in a generic body exited $RC, expected the stop's 1" "$(cat gdrop.err)"
stderr_is gdrop \
    "budget: the arena made at gdrop.blz:17 crossed its growth cap of 256 bytes and reached 256 bytes in use, $TAIL" \
    "  its refusal dropped by the bare call in fill<Bag> at gdrop.blz:12" \
    "  called from main at gdrop.blz:22"

sed 's/        v.push(i)$/        const r = v.push(i)\n        if r.ok == false\n            return\n        end/' drop.blz > handled.blz
run handled
[ "$RC" -eq 0 ] || fail "a refusal the program handled stopped ($RC)" "$(cat handled.err)"
[ ! -s handled.err ] || fail "a handled refusal printed a report" "$(cat handled.err)"

# ── 2b. memory that the system refuses is no crossing: `overflowed()` has
# nothing to say of it, so a bare push would lose the element. It stops ────────
cat > system.blz <<'BLZ'
fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    a.setGrowthCap(1 << 38)
    a.setOomPolicy(1)
    const p: *u8 = a.tryAllocBytes(1 << 36)
    println(p == null)
end
BLZ
# EVIDENCE(contrib-errors): an arena that the system refuses memory stops the program
if (ulimit -v 8000000) 2>/dev/null; then   # macOS has no such limit
    RC=0
    (ulimit -v 8000000; exec "$REPO/blitz.sh" run system.blz) > system.out 2> system.err || RC=$?
    [ "$RC" -eq 1 ] || fail "memory that the system refused exited $RC, expected the stop's 1" "$(cat system.out system.err)"
    [ ! -s system.out ] || fail "it was told as the budget's: [$(cat system.out)]"
    # EVIDENCE(memory-malloc-stops): with 8 GB of addresses a request of 64 GB stops, under OomPolicy.Fail
    grep -q 'Arena OOM: malloc(' system.err || fail "it stopped for another reason" "$(cat system.err)"
fi

# ── 3. OomPolicy.Abort: the crossing stops at the allocation ───────────────────────
sed '/setOomPolicy/d' mark.blz > abort.blz
run abort
[ "$RC" -eq 1 ] || fail "a crossing under OomPolicy.Abort exited $RC" "$(cat abort.err)"
[ ! -s abort.out ] || fail "the program ran past a crossing under OomPolicy.Abort: [$(cat abort.out)]"
stderr_is abort \
    "budget: the arena made at abort.blz:8 had 4096 bytes in use and needed 2048 more, past its growth cap of 4096 bytes — under OomPolicy.Abort, the default policy, a crossing stops the program; to handle it as a value, call arena.setOomPolicy(1) and read arena.overflowed()" \
    "  needed by the allocation in grow at abort.blz:3" \
    "  called from main at abort.blz:11"

# ── 4. any other stop names it too ───────────────────────────────────────────
sed 's/    println("done")/    const big: i64 = 9223372036854775807\n    println(big + 1)/' mark.blz > other.blz
run other
[ "$RC" -eq 1 ] || fail "the overflow after a crossing exited $RC" "$(cat other.err)"
stderr_is other \
    "budget: the arena made at other.blz:8 crossed its growth cap of 4096 bytes and reached 8192 bytes in use, $TAIL" \
    "overflow: big + 1 at other.blz:14" \
    "  called from main at other.blz:14"

if $HAS_CHAIN; then
    cat > sig.blz <<'BLZ'
struct Node
    value: i64
    next: *Node
end

fn grow(a: *Arena, n: i64)
    for i in 0 .. n
        const p: *u8 = a.allocBytes(2048)
    end
end

fn second_value(n: *Node) -> i64
    const nx: *Node = n.next
    return nx.value
end

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    a.setGrowthCap(4096)
    a.setOomPolicy(1)
    grow(&a, 4)
    mut n: *Node = Node.alloc(&a)   // 16 bytes more: 8208
    println(second_value(n))
end
BLZ
    run sig
    [ "$RC" -eq 139 ] || fail "a null dereference after a crossing exited $RC, expected the signal's 139" "$(cat sig.err)"
    stderr_is sig \
        "budget: the arena made at sig.blz:18 crossed its growth cap of 4096 bytes and reached 8208 bytes in use, $TAIL" \
        "null dereference at sig.blz:14 in second_value" \
        "  called from main at sig.blz:24"
fi

# ── 5. no reset or destroy reached it: named as the process exits ────────────
cat > leave.blz <<'BLZ'
fn grow(a: *Arena, n: i64)
    for i in 0 .. n
        const p: *u8 = a.allocBytes(2048)
    end
end

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    a.setGrowthCap(4096)
    a.setOomPolicy(1)
    grow(&a, 4)
    println("leaving")
    exit(0)
end
BLZ
run leave
[ "$RC" -eq 1 ] || fail "exit(0) past an unobserved crossing exited $RC, expected the stop's 1" "$(cat leave.err)"
[ "$(cat leave.out)" = "leaving" ] || fail "the program's output before exit is lost: [$(cat leave.out)]"
stderr_is leave \
    "budget: the arena made at leave.blz:8 crossed its growth cap of 4096 bytes and reached 8192 bytes in use, $TAIL" \
    "  crossed by the allocation in grow at leave.blz:3" \
    "  called from main at leave.blz:12"

# ── 6. a `blz test` child: the FAILED line, and the trace file's stop record ─
cat > unit.blz <<'BLZ'
fn grow(a: *Arena, n: i64)
    for i in 0 .. n
        const p: *u8 = a.allocBytes(2048)
    end
end

test "unread"
    mut a = Arena.new(1024)
    defer a.destroy()
    a.setGrowthCap(4096)
    a.setOomPolicy(1)
    grow(&a, 4)
end

test "read"
    mut a = Arena.new(1024)
    defer a.destroy()
    a.setGrowthCap(4096)
    a.setOomPolicy(1)
    grow(&a, 4)
    assertTrue(a.overflowed())?
end
BLZ
RC=0
"$REPO/blitz.sh" test unit.blz --trace=arenas --trace-file=unit.jsonl > unit.out 2>&1 || RC=$?
[ "$RC" -eq 1 ] || fail "a suite with an unobserved crossing exited $RC" "$(cat unit.out)"
REPORT="budget: the arena made at unit.blz:8 crossed its growth cap of 4096 bytes and reached 8192 bytes in use, $TAIL"
grep -qxF "test unread ... FAILED: $REPORT" unit.out || fail "the FAILED line does not carry the budget report" "$(cat unit.out)"
grep -qxF "test read ... ok" unit.out || fail "the observed crossing failed its test" "$(cat unit.out)"
LAST=$(jq -c 'select(.test == "unread")' unit.jsonl | tail -n 1)
[ "$(jq -r '.trace' <<< "$LAST")" = "stop" ] || fail "the unread test's last trace record is not its stop" "$LAST"
[ "$(jq -r '.report' <<< "$LAST")" = "$REPORT" ] || fail "the stop record does not carry the budget report" "$LAST"
[ "$(jq -c 'select(.test == "read" and .trace == "stop")' unit.jsonl)" = "" ] || fail "the observed crossing wrote a stop record" "$(cat unit.jsonl)"

# ── 7. no driver: the report alone ───────────────────────────────────────────
"$BLITZC" mark.blz mark.c > /dev/null 2>&1 || fail "blitzc rejected mark.blz"
gcc $BLZ_CSEM -I "$REPO/lib" mark.c -o mark.bin -O0 -lm -lpthread -w || fail "gcc rejected mark.c"
RC=0
./mark.bin > bare.out 2> bare.err || RC=$?
[ "$RC" -eq 1 ] || fail "the bare binary exited $RC past an unobserved crossing"
printf '%s\n' "budget: the arena made at mark.blz:8 crossed its growth cap of 4096 bytes and reached 8192 bytes in use, $TAIL" > bare.want
diff bare.want bare.err > bare.diff || fail "the bare binary's report differs" "$(cat bare.diff)"

echo "PASS api_test_arena_budget.sh"
