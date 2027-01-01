#!/usr/bin/env bash
# Every stop names its .blz site and the chain that reached it (R70 R1).
#
# A signal — a null dereference, a runaway recursion — used to reach the author
# as the shell's "Segmentation fault" against a line of blitz.sh. Under `blz run`
# and `blz test` it is now a headline in Blitz terms and one `called from` line
# per Blitz frame; a stop that prints its own report (bounds, overflow, a
# contract, an Error out of main) keeps that report and gains the same lines.
#
# Needs the api_test shape: every case is a program that STOPS, read through the
# launcher's stderr and exit status, and half of the `test` cases are tests that
# fail. Each property is paired with its control: the chain is absent where it
# must be (a passing `stops` test, a run with no driver), not only present.
# EVIDENCE(readme-contract-stop-report): a contract stop exits non-zero with the condition, its values, the call and the chain
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

# The chain is Linux, Windows and macOS with a namer — binutils' or LLVM's, or
# atos — (blz_stop_chain_platform). Where the runtime does not build it there is
# nothing to assert, and saying so is the whole test: a silent pass would read
# as coverage.
. "$REPO/tools/stop_chain.sh"
if ! blz_stop_chain_platform; then
    . "$REPO/tools/unchecked.sh"
    blz_not_here "api_test_stop_chain.sh" "a platform the stop chain is built on (blz_stop_chain_platform)"
fi

# The launcher is run from the program's own directory, so a site reads as the
# author spelled the file.
cd "$TMP" || fail "cannot cd to the scratch directory"
# run <name> [flags]: stdout in $name.out, stderr in $name.err, status in RC.
run() {
    local name="$1"; shift
    RC=0
    "$REPO/blitz.sh" run "$name.blz" "$@" > "$name.out" 2> "$name.err" || RC=$?
}
# The whole of stderr is exactly these lines.
stderr_is() {
    local name="$1"; shift
    printf '%s\n' "$@" > "$name.want"
    diff "$name.want" "$name.err" > "$name.diff" 2>&1 || { cat "$name.diff"; fail "$name: stderr is not the report expected"; }
}
# The count N of the `(×N)` on line <n> of <name>.err, commas removed.
times_on() { sed -n "${2}p" "$1.err" | sed -n 's/.*(×\([0-9,]*\))$/\1/p' | tr -d ','; }

# ── 1. A null dereference names its line, its function and its caller ────────
cat > list.blz <<'BLZ'
struct Node
    value: i64
    next: *Node
end

fn second_value(n: *Node) -> i64
    const nx: *Node = n.next
    return nx.value
end

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    mut n: *Node = Node.alloc(&a)
    println("before")
    println(second_value(n))
end
BLZ
run list
[ "$RC" -eq 139 ] || fail "null dereference: exit status $RC, expected the signal's own (139)"
stderr_is list "null dereference at list.blz:8 in second_value" "  called from main at list.blz:16"
# stdout is a file here, so it is fully buffered, and the handler may not flush
# (R70 D8): what the buffer held is lost on a signal. The control —
# that a flush before the signal keeps it — is test/api_test_stdout_buffering.sh.
[ -z "$(cat list.out)" ] || fail "null dereference: the handler flushed stdout, which it may not do (not async-signal-safe): [$(cat list.out)]"

# At -O3 gcc inlines second_value into main and may move its load to where
# the value is used, so which of the two lines the fault is charged to is the
# optimizer's choice. What holds is that the report is still a null dereference
# at a line of this program, reached through main's call on line 16.
run list --release
[ "$RC" -eq 139 ] || fail "null dereference --release: exit status $RC"
grep -qE '^null dereference at list\.blz:(8 in second_value|16 in main)$' list.err || { cat list.err; fail "null dereference --release: headline"; }
grep -qE 'main at list\.blz:16$|in main$' list.err || { cat list.err; fail "null dereference --release: main's call is not in the report"; }

# ── 2. A runaway recursion is one line with its count ───────────────────────
cat > rec.blz <<'BLZ'
fn depth(n: i64) -> i64
    if n < 0 return 0 end
    return depth(n + 1) + 1
end

fn main()
    println(depth(1))
end
BLZ
run rec
[ "$RC" -eq 139 ] || fail "runaway recursion: exit status $RC, expected 139"
[ "$(wc -l < rec.err)" -eq 2 ] || { cat rec.err; fail "runaway recursion: expected two lines, the recursion collapsed into one"; }
grep -qE '^stack overflow: depth at rec\.blz:3 in depth \(×[0-9,]+\)$' rec.err || { cat rec.err; fail "runaway recursion: headline"; }
[ "$(sed -n 2p rec.err)" = "  called from main at rec.blz:7" ] || { cat rec.err; fail "runaway recursion: the caller of the recursion"; }
# The count is the stack's, not a constant: every frame of an 8 MB stack that a
# 48-byte frame fills is far more than this.
N=$(times_on rec 1)
[ -n "$N" ] && [ "$N" -gt 10000 ] || fail "runaway recursion: count '$N' is not the number of frames"

# At -O3 gcc inlines depth into itself; the frames it merged are counted too
# (addr2line -i), so the count is still the recursion's.
run rec --release
[ "$RC" -eq 139 ] || fail "runaway recursion --release: exit status $RC"
grep -qE '^stack overflow: depth at rec\.blz:3 in depth \(×[0-9,]+\)$' rec.err || { cat rec.err; fail "runaway recursion --release: headline"; }
grep -qxF "  called from main at rec.blz:7" rec.err || { cat rec.err; fail "runaway recursion --release: the caller of the recursion"; }
NR3=$(times_on rec 1)
[ -n "$NR3" ] && [ "$NR3" -gt 10000 ] || fail "runaway recursion --release: count '$NR3'"

# A cycle of two functions is collapsed as a cycle.
cat > ping.blz <<'BLZ'
fn ping(n: i64) -> i64
    return pong(n + 1) + 1
end

fn pong(n: i64) -> i64
    if n < 0 return 0 end
    return ping(n + 1) + 1
end

fn main()
    println(ping(1))
end
BLZ
run ping
[ "$RC" -eq 139 ] || fail "mutual recursion: exit status $RC"
grep -qE '^stack overflow: (ping|pong) at ping\.blz:[0-9]+ in (ping|pong)' ping.err || { cat ping.err; fail "mutual recursion: headline"; }
grep -qE '^  called from pong at ping\.blz:7 \(×[0-9,]+\)$' ping.err || { cat ping.err; fail "mutual recursion: pong's call is not collapsed"; }
grep -qE '^  called from ping at ping\.blz:2 \(×[0-9,]+\)$' ping.err || { cat ping.err; fail "mutual recursion: ping's call is not collapsed"; }
[ "$(tail -1 ping.err)" = "  called from main at ping.blz:11" ] || { cat ping.err; fail "mutual recursion: the caller of the cycle"; }
[ "$(wc -l < ping.err)" -le 5 ] || { head -8 ping.err; fail "mutual recursion: the cycle was printed frame by frame"; }

# ── 3. A stack overflow inside a spawned task (its own alternate stack) ──────
cat > task.blz <<'BLZ'
import "std/concurrency.blz"

fn depth(n: i64) -> i64
    if n < 0 return 0 end
    return depth(n + 1) + 1
end

fn worker(ch: Channel<i64>) performs sync
    ch.send(depth(1))?
end

fn main() performs sync
    mut a = Arena.new(65536)
    defer a.destroy()
    mut ch: Channel<i64> = Channel.new(&a, 1)
    spawn(&a) worker(ch)
    const r: Result<i64> = ch.recv(&a)
    println(r.value)
end
BLZ
run task
[ "$RC" -eq 139 ] || fail "task stack overflow: exit status $RC, expected 139"
grep -qE '^stack overflow: depth at task\.blz:5 in depth \(×[0-9,]+\)$' task.err || { cat task.err; fail "task stack overflow: headline"; }
grep -qxF "  called from worker at task.blz:9" task.err || { cat task.err; fail "task stack overflow: the task's own function"; }
# A task's stack is smaller than main's, and the count says so.
NT=$(times_on task 1)
[ -n "$NT" ] && [ "$NT" -gt 100 ] && [ "$NT" -lt "$N" ] || fail "task stack overflow: count '$NT' is not a task stack's (main's was $N)"

# ── 4. The chain goes beneath the stops that print their own report ─────────
cat > bounds.blz <<'BLZ'
fn pick(v: *Vec<i64>, i: i64) -> i64
    return v[i]
end

fn middle(v: *Vec<i64>) -> i64
    return pick(v, 3)
end

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    mut v: Vec<i64> = Vec.new(&a, 4)
    v.push(1)
    println(middle(&v))
end
BLZ
run bounds
[ "$RC" -eq 1 ] || fail "bounds: exit status $RC, expected the stop's own (1)"
stderr_is bounds "bounds: v[i] (index 3, length 1) at bounds.blz:2" \
    "  called from pick at bounds.blz:2" "  called from middle at bounds.blz:6" "  called from main at bounds.blz:14"

cat > contract.blz <<'BLZ'
fn halve(n: i64) -> i64
    require n % 2 == 0
    return n / 2
end

fn middle(n: i64) -> i64
    return halve(n) + 1
end

fn main()
    println(middle(7))
end
BLZ
run contract
[ "$RC" -eq 1 ] || fail "contract: exit status $RC"
stderr_is contract "precondition: n % 2 == 0 (1 == 0) — halve(n) at contract.blz:7" \
    "  called from halve at contract.blz:2" "  called from middle at contract.blz:7" "  called from main at contract.blz:11"

cat > overflow.blz <<'BLZ'
fn bump(n: i64) -> i64
    return n + 1
end

fn main()
    const big: i64 = 9223372036854775807
    println(bump(big))
end
BLZ
run overflow
[ "$RC" -eq 1 ] || fail "overflow: exit status $RC"
stderr_is overflow "overflow: n + 1 at overflow.blz:2" "  called from bump at overflow.blz:2" "  called from main at overflow.blz:7"

cat > qmain.blz <<'BLZ'
fn parse(s: string) -> Result<i64>
    if s.length == 0 return Error(LookupError.Empty, "empty") end
    return Ok(1)
end

fn main()
    const n: i64 = parse("")?
    println(n)
end
BLZ
run qmain
[ "$RC" -eq 1 ] || fail "an Error out of main: exit status $RC"
stderr_is qmain "Fatal error propagating to main: empty" "  called from main at qmain.blz:7"

# ── 4b. A frame names the line that ran, whatever shape its lowering has ────
# C counts lines on from the last `#line` directive, so a statement whose C
# spans several lines charged its later lines to lines PAST it (#264): the exit
# of a `?` in main after the defers it runs, the check after a field write, the
# body of a one-line `if`. Each is a line the program never reached there.
cat > qdefer.blz <<'BLZ'
fn parse(s: string) -> Result<i64>
    if s.length == 0 return Error(LookupError.Empty, "empty") end
    return Ok(1)
end

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    const n: i64 = parse("")?
    println(n)
    println(n + 1)
end
BLZ
run qdefer
[ "$RC" -eq 1 ] || fail "an Error out of main past its defers: exit status $RC"
stderr_is qdefer "Fatal error propagating to main: empty" "  called from main at qdefer.blz:9"

cat > inlineif.blz <<'BLZ'
fn pick(v: *Vec<i64>, i: i64) -> i64
    return v[i]
end

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    mut v: Vec<i64> = Vec.new(&a, 4)
    v.push(1)
    if v.length > 0 println(pick(&v, 3)) end
end
BLZ
run inlineif
[ "$RC" -eq 1 ] || fail "a stop under a one-line if: exit status $RC"
stderr_is inlineif "bounds: v[i] (index 3, length 1) at inlineif.blz:2" \
    "  called from pick at inlineif.blz:2" "  called from main at inlineif.blz:10"

cat > invwrite.blz <<'BLZ'
struct Account
    balance: i64
    invariant balance >= 0
end

fn main()
    mut acc = Account { balance: 5 }
    acc.balance = 0 - 1
    println(acc.balance)
end
BLZ
run invwrite
[ "$RC" -eq 1 ] || fail "an invariant a write breaks: exit status $RC"
# The verifier's note that the invariant is checked at run time (C002) comes
# first; it is not what this test is about, and pinning it would make this
# test the one that catches C002's ablation.
grep -v '^C002: ' invwrite.err > invwrite.chain; mv invwrite.chain invwrite.err
stderr_is invwrite "invariant: balance >= 0 (-1 >= 0) — acc.balance = 0 - 1 at invwrite.blz:8" \
    "  called from the invariant of Account at invwrite.blz:3" "  called from main at invwrite.blz:8"

# A stop inside std/ is placed by its chain: the std/ frame is named as
# std/<module>.blz, never by the directory this checkout is in.
cat > stdstop.blz <<'BLZ'
fn shrink(v: *Vec<i64>) -> Result<void>
    v.truncate(9)
    return Ok()
end

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    mut v: Vec<i64> = Vec.new(&a, 4)
    v.push(1)
    shrink(&v)?
end
BLZ
run stdstop
[ "$RC" -eq 1 ] || { cat stdstop.err; fail "a stop inside std/: exit status $RC"; }
grep -qE '^  called from Vec<i64>\.truncate at std/vec\.blz:[0-9]+$' stdstop.err || { cat stdstop.err; fail "a stop inside std/: no std/vec.blz frame named as written"; }
grep -qxF "  called from shrink at stdstop.blz:2" stdstop.err || { cat stdstop.err; fail "a stop inside std/: the user's call is not in the chain"; }
grep -qF "$REPO" stdstop.err && { cat stdstop.err; fail "a stop inside std/: the report names this machine's checkout directory"; }

# A module's private member of a generic struct is C-qualified by its module
# (`Mod_a__Vec_pick_i64`, #740); its frame is still named as written.
mkdir -p modstop/a
cat > modstop/a/lib.blz <<'BLZ'
generic fn Vec_pick<T>(v: *Vec<T>, i: i64) -> T
    return v[i]
end

pub fn a_run(arena: *Arena) -> i64
    mut v: Vec<i64> = Vec.new(arena, 2)
    v.push(1)
    return v.pick(5)
end
BLZ
cat > modstop/main.blz <<'BLZ'
import "a/lib.blz"

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    println(a_run(&arena))
end
BLZ
cd modstop || fail "cannot cd to modstop"; run main; cd .. || fail "cannot cd back"
[ "$RC" -eq 1 ] || { cat modstop/main.err; fail "a stop in a module's private member: exit status $RC"; }
grep -qxF "  called from Vec<i64>.pick at a/lib.blz:2" modstop/main.err || { cat modstop/main.err; fail "a module's private generic member: its frame is not named as written"; }
grep -qF "Mod_a__" modstop/main.err && { cat modstop/main.err; fail "a module's private generic member: the report names its C symbol"; }

# ── 4c. A frame is named as its author spells it, never by its C symbol ─────
# (#240) addr2line knows a function by the symbol it was emitted as: an
# instance of a generic (`Shelf_ptr_P_get`, `pick_Vec_i64`), a closure and the
# function made for it at its call site (`__clo_0`, `apply__clo0`), an
# invariant's checker. The compiler records, in the binary, the name each is
# written by, and the chain reads it.
# One program, three entry points: `which` picks the stop, so every case's
# lines are the same lines.
cat > names.src <<'BLZ'
generic struct Shelf<T>
    items: Vec<T>
end

generic fn Shelf_get<T>(s: *Shelf<T>, i: i64) -> T
    return s.items[i]
end

generic fn pick<T>(v: *Vec<T>, i: i64) -> T
    return v[i]
end

struct P
    x: i64
end

fn apply(x: i64, f: fn(i64) -> i64) -> i64
    return f(x)
end

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    const which: string = "WHICH"
    if which.eq("method")
        mut s = Shelf<*P> { items: Vec.new(&a, 2) }
        println(s.get(4).x)
    elif which.eq("nested")
        mut vv: Vec<Vec<i64>> = Vec.new(&a, 2)
        println(pick<Vec<i64>>(&vv, 1).length)
    else
        println(apply(5, fn(n: i64) -> i64 return n * 9223372036854775807 end))
    end
end
BLZ
for w in method nested closure; do sed "s/WHICH/$w/" names.src > "names_$w.blz"; done
run names_method
[ "$RC" -eq 1 ] || { cat names_method.err; fail "a generic struct's method: exit status $RC"; }
stderr_is names_method "bounds: s.items[i] (index 4, length 0) at names_method.blz:6" \
    "  called from Shelf<*P>.get at names_method.blz:6" "  called from main at names_method.blz:27"
run names_nested
[ "$RC" -eq 1 ] || { cat names_nested.err; fail "a generic instance over a generic: exit status $RC"; }
stderr_is names_nested "bounds: v[i] (index 1, length 0) at names_nested.blz:10" \
    "  called from pick<Vec<i64>> at names_nested.blz:10" "  called from main at names_nested.blz:30"
run names_closure
[ "$RC" -eq 1 ] || { cat names_closure.err; fail "a closure: exit status $RC"; }
stderr_is names_closure "overflow: n * 9223372036854775807 at names_closure.blz:32" \
    "  called from the closure passed to apply at names_closure.blz:32" "  called from apply at names_closure.blz:18" \
    "  called from main at names_closure.blz:32"
# At -O3 gcc inlines the instance into main; addr2line -i still reports the
# inlined frame, by its symbol, and the frame is named from the same table.
run names_nested --release
[ "$RC" -eq 1 ] || { cat names_nested.err; fail "a generic instance --release: exit status $RC"; }
grep -qxF "  called from pick<Vec<i64>> at names_nested.blz:10" names_nested.err || { cat names_nested.err; fail "a generic instance --release: the inlined frame is not named as written"; }
# A binary with no table (C a compiler before it emitted C one) keeps the
# symbol: a frame is never dropped for want of a name.
# Built here, not read from build/programs/names_method: that name is every run's of a
# program so named, and a concurrent one may have replaced it.
. "$REPO/tools/stop_chain.sh"
BLITZ_HOME="$REPO" "$BLITZC" run names_method.blz names_method.c > /dev/null 2>&1 || fail "control: names_method.blz did not compile"
gcc $BLZ_CSEM -I "$REPO/lib" names_method.c -o names_method.bin -O0 $BLZ_CCHAIN -lm -w || fail "control: gcc"
objcopy --remove-section=.blitz.frames names_method.bin "$TMP/names.notable" 2>/dev/null || fail "control: objcopy could not remove the frame table"
{ BLITZ_CRASH_FILE="$TMP/side.notable" "$TMP/names.notable" > /dev/null 2>&1; } 2>/dev/null
blz_stop_chain "$TMP/names.notable" "$TMP/side.notable" "$REPO" 2> notable.err
grep -qxF "  called from Shelf_ptr_P_get at names_method.blz:6" notable.err || { cat notable.err; fail "control: without the table the frame is not its symbol"; }

# ── 4d. The chain is named from the binary that ran ──────────────────────────
# `blz run` installs its binary at build/<name>, which the next run of any
# program of that name replaces — while the first may still be running. The
# chain used to be named from that path after the run, so a run whose binary
# was replaced meanwhile was named from the other program's debug information:
# `null dereference (no Blitz frame was on the stack)`, or lines it never ran.
# Here the program waits on stdin; build/programs/held is replaced by another program
# while it waits, and its chain must still be its own.
cat > held.blz <<'BLZ'
struct Node
    value: i64
    next: *Node
end

fn second_value(n: *Node) -> i64
    const nx: *Node = n.next
    return nx.value
end

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    mut n: *Node = Node.alloc(&a)
    const line: string = Stdin.readLine(&a, 64) ?? ""
    println(line.length + second_value(n))
end
BLZ
mkdir -p other
printf 'fn main()\n    println(1)\nend\n' > other/held.blz
mkfifo held.in
RC=0
"$REPO/blitz.sh" run held.blz < held.in > held.out 2> held.err &
HELD=$!
exec 7> held.in
# Wait until this run is executing (its own name for the binary exists: blz_run's is in a folder of its own), then
# install another program at build/programs/held and let the first one go on.
for _ in $(seq 1 600); do
    compgen -G "$REPO/build/programs/.held.run.*" > /dev/null && break
    compgen -G "$REPO/build/programs/.*-*-*/run.held" > /dev/null && break
    sleep 0.1
done
( cd other && "$REPO/blitz.sh" run held.blz > /dev/null 2>&1 ) || fail "held: the second program did not run"
echo go >&7
exec 7>&-
wait "$HELD" || RC=$?
[ "$RC" -eq 139 ] || { cat held.err; fail "held: exit status $RC, expected 139"; }
stderr_is held "null dereference at held.blz:8 in second_value" "  called from main at held.blz:16"

# No report names the launcher, the generated C or the runtime.
for f in list rec ping task bounds contract overflow qmain qdefer inlineif invwrite stdstop names_method names_nested names_closure held; do
    grep -qE 'blitz\.sh|preamble\.h|user_output|<generated>|Segmentation fault|__clo|__blitz_|__check_invariants|_i64_' "$f.err" && { cat "$f.err"; fail "$f: the report names something that is not the program"; }
done

# ── 5. Controls: the record is the driver's, and only when it asks ──────────
# With no BLITZ_CRASH_FILE the program ends as the signal ends it and writes
# nothing; with one, the record goes to that file and stderr stays empty.
BIN="$REPO/build/programs/list"
"$REPO/blitz.sh" run list.blz > /dev/null 2>&1
[ -x "$BIN" ] || fail "control: the launcher did not leave build/programs/list"
# (The braces send this shell's own "Segmentation fault" line to /dev/null.)
RC=0; { "$BIN" > /dev/null 2> alone.err; } 2>/dev/null || RC=$?
[ "$RC" -eq 139 ] || fail "control: without a driver the program exited $RC, expected 139"
[ ! -s alone.err ] || { cat alone.err; fail "control: without a driver the program wrote to stderr"; }
RC=0; { BLITZ_CRASH_FILE="$TMP/side" "$BIN" > /dev/null 2> side.err; } 2>/dev/null || RC=$?
[ "$RC" -eq 139 ] || fail "control: with a side file the program exited $RC, expected 139"
[ ! -s side.err ] || { cat side.err; fail "control: the record went to the program's stderr"; }
grep -qx "H null dereference" "$TMP/side" || fail "control: the side file holds no record"

# ── 6. `blz test`: a failed test's chain, under the test's name ─────────────
cat > chain_test.blz <<'BLZ'
struct Node
    value: i64
    next: *Node
end

fn second_value(n: *Node) -> i64
    const nx: *Node = n.next
    return nx.value
end

fn halve(n: i64) -> i64
    require n % 2 == 0
    return n / 2
end

struct Row
    n: i64
end

test "passes"
    assertEq(halve(4), 2)?
end

test "second of a one-node list"
    mut n: *Node = Node.alloc(ambient)
    assertEq(second_value(n), 1)?
end

test "an odd number stops" stops "precondition: n % 2 == 0"
    println(halve(7))
end

test "a stop nobody asked for"
    assertEq(halve(9), 4)?
end

test "rows" cases [
    Row { n: 2 },
    Row { n: 3 }
]
    assertEq(halve(case.n), 1)?
end
BLZ
RC=0
"$REPO/blitz.sh" test chain_test.blz > chain_test.out 2> chain_test.err || RC=$?
[ "$RC" -eq 1 ] || { cat chain_test.out chain_test.err; fail "test: exit status $RC, expected 1"; }
grep -qF "test result: FAILED. 2 passed; 3 failed" chain_test.out || { cat chain_test.out; fail "test: the reporter's verdict"; }
printf '%s\n' \
    "test second of a one-node list: null dereference at chain_test.blz:8 in second_value" \
    "  called from test second of a one-node list at chain_test.blz:26" \
    "test a stop nobody asked for: precondition: n % 2 == 0 (1 == 0) — halve(9) at chain_test.blz:34" \
    "  called from halve at chain_test.blz:12" \
    "  called from test a stop nobody asked for at chain_test.blz:34" \
    "test rows case[1]: precondition: n % 2 == 0 (1 == 0) — halve(case.n) at chain_test.blz:41" \
    "  called from halve at chain_test.blz:12" \
    "  called from test rows case[1] at chain_test.blz:41" > chain_test.want
# The `stops` test that passed asked for its stop: it has no chain here.
diff chain_test.want chain_test.err > chain_test.diff 2>&1 || { cat chain_test.diff; fail "test: the chains of the failed tests"; }

# ── LLVM's tools name the same chain ────────────────────────────────────────
# A machine whose toolchain is LLVM's has llvm-addr2line, llvm-nm and
# llvm-objcopy where binutils' would be (blz_chain_tool). The same tests, run
# with binutils' three taken off PATH, report the same lines — the test names
# come from the frame table, so objcopy's substitute is read too. Without the
# LLVM tools the row cannot run here, and the last line says so.
LLVM_ROW="LLVM's namer was not checked: llvm-addr2line, llvm-nm and llvm-objcopy are not all on PATH"
if command -v llvm-addr2line >/dev/null 2>&1 && command -v llvm-nm >/dev/null 2>&1 && command -v llvm-objcopy >/dev/null 2>&1; then
    # Every program on PATH but binutils' three, first directory first.
    mkdir "$TMP/llvm_path"
    IFS=: read -ra path_dirs <<< "$PATH"
    for d in "${path_dirs[@]}"; do
        [ -d "$d" ] && ln -s "$d"/* "$TMP/llvm_path/" 2>/dev/null
    done
    rm -f "$TMP/llvm_path/addr2line" "$TMP/llvm_path/nm" "$TMP/llvm_path/objcopy"
    [ "$(PATH="$TMP/llvm_path" blz_chain_tool addr2line) $(PATH="$TMP/llvm_path" blz_chain_tool nm) $(PATH="$TMP/llvm_path" blz_chain_tool objcopy)" = "llvm-addr2line llvm-nm llvm-objcopy" ] \
        || fail "LLVM row: binutils' tools are still on the PATH the row runs with"
    RC=0
    PATH="$TMP/llvm_path" "$REPO/blitz.sh" test chain_test.blz > chain_llvm.out 2> chain_llvm.err || RC=$?
    [ "$RC" -eq 1 ] || { cat chain_llvm.out chain_llvm.err; fail "LLVM row: exit status $RC, expected 1"; }
    diff chain_test.want chain_llvm.err > chain_llvm.diff 2>&1 || { cat chain_llvm.diff; fail "LLVM row: the chains named with LLVM's tools differ from binutils'"; }
    LLVM_ROW="and so do LLVM's tools"
fi

echo "ok: a signal and every stop name their .blz site and the calls that reached it, under run and test; $LLVM_ROW"
