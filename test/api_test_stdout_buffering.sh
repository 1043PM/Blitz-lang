#!/usr/bin/env bash
# stdout is fully buffered when it is not a terminal, and every stop flushes it
# before writing its report (R70 R6.3, D8).
#
# The rule has two halves, and each is pinned with its control:
#   1. A stop — an overflow, a bounds stop, a contract, an Error out of main,
#      the harness's FAILED line for a test that stopped — never appears before
#      output the program had already printed: stdout is complete, and when
#      both streams land on one pipe the report is the last line.
#   2. The buffer is real: a signal, whose handler may not flush (R1), loses
#      what the buffer held; an explicit `Stdout.flush()` before it keeps it.
#      Without this half, an unbuffered stdout would pass the first.
#
# Needs the api_test shape: the subject is which bytes reach a pipe and a file,
# and in what order, which a `test` block cannot observe from inside.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && [ ! -f "$BLITZC" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
[ -f "$BLITZC" ] || fail "no compiler at $BLITZC"
BLITZC="$(cd -- "$(dirname -- "$BLITZC")" && pwd)/$(basename -- "$BLITZC")"   # absolute: the programs are built from the scratch directory
cd "$TMP" || fail "cannot cd to the scratch directory"
export BLITZ_HOME="$REPO"      # the prelude resolves through it when the compiler runs outside the checkout

# build <name>: compile $name.blz to $name.exe as `blz run` does (no driver).
build() {
    "$BLITZC" run "$1.blz" "$1.c" > "$1.fe" 2>&1 || { cat "$1.fe"; fail "$1: the front end rejected the program"; }
    gcc $BLZ_CSEM -I "$REPO/lib" "$1.c" -o "$1.exe" -O0 -lm -w || fail "$1: gcc rejected the program"
}
# Every line 0..N-1, as the programs print them.
LINES=3000
seq 0 $((LINES - 1)) > want.out

# ── 1. A stop flushes what the program printed, then reports ────────────────
# Three stops of different owners (overflow, bounds, a contract) and the
# Error-out-of-main report: every one goes through the one stop helper.
cat > overflow.blz <<'BLZ'
fn main()
    for i in 0 .. 3000
        println(i)
    end
    const big: i64 = 9223372036854775807
    println(big + 1)
end
BLZ
cat > bounds.blz <<'BLZ'
fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    mut v: Vec<i64> = Vec.new(&a, 4)
    v.push(1)
    for i in 0 .. 3000
        println(i)
    end
    println(v[7])
end
BLZ
cat > contract.blz <<'BLZ'
fn halve(n: i64) -> i64
    require n % 2 == 0
    return n / 2
end

fn main()
    for i in 0 .. 3000
        println(i)
    end
    println(halve(3))
end
BLZ
cat > main_error.blz <<'BLZ'
enum Failure
    Boom
end

fn boom() -> Result<i64>
    return Error(Failure.Boom, "boom")
end

fn main()
    for i in 0 .. 3000
        println(i)
    end
    const n: i64 = boom()?
    println(n)
end
BLZ
check_stop() {
    local name="$1" report="$2" rc=0
    build "$name"
    # stdout to a FILE: complete.
    "./$name.exe" > "$name.out" 2> "$name.err" || rc=$?
    [ "$rc" -eq 1 ] || fail "$name: exit status $rc, expected 1"
    diff -q want.out "$name.out" > /dev/null || fail "$name: stdout to a file is not the $LINES lines printed before the stop ($(wc -l < "$name.out") lines)"
    grep -qF "$report" "$name.err" || fail "$name: the report is not on stderr: $(cat "$name.err")"
    # both streams on ONE pipe: the report is the last line, after every line printed.
    rc=0
    "./$name.exe" > "$name.merged" 2>&1 || rc=$?
    [ "$(tail -n 1 "$name.merged")" = "$(grep -F "$report" "$name.err")" ] \
        || fail "$name: on one pipe the report must be the LAST line, after the output: $(tail -n 3 "$name.merged")"
    diff -q want.out <(head -n "$LINES" "$name.merged") > /dev/null \
        || fail "$name: on one pipe the lines printed before the stop are not all ahead of the report"
    [ "$(wc -l < "$name.merged")" -eq $((LINES + 1)) ] || fail "$name: on one pipe, more than the output and the report: $(wc -l < "$name.merged") lines"
}
check_stop overflow "overflow: big + 1 at overflow.blz:6"
check_stop bounds "bounds: v[7] (index 7, length 1) at bounds.blz:9"
check_stop contract "precondition: n % 2 == 0 (1 == 0)"
check_stop main_error "Fatal error propagating to main: boom"

# ── 2. Under the harness, a test's output reaches the pipe before its FAILED line
cat > harness.blz <<'BLZ'
test "prints then stops"
    for i in 0 .. 3000
        println(i)
    end
    const big: i64 = 9223372036854775807
    println(big + 1)
end

test "after it, still runs"
    println("after")
    assertEq(1, 1)?
end
BLZ
"$BLITZC" harness.blz harness.c > harness.fe 2>&1 || { cat harness.fe; fail "harness: the front end rejected the test file"; }
gcc $BLZ_CSEM -I "$REPO/lib" harness.c -o harness.exe -O0 -lm -w || fail "harness: gcc rejected the test file"
rc=0
./harness.exe > harness.merged 2>&1 || rc=$?
[ "$rc" -ne 0 ] || fail "harness: a suite with a stopped test exited 0"
{
    echo "running 2 tests"
    printf 'test prints then stops ... '
    cat want.out
    echo "FAILED: overflow: big + 1 at harness.blz:6"
    echo "test after it, still runs ... after"
    echo "ok"
    echo ""
    echo "test result: FAILED. 1 passed; 1 failed"
} > harness.want
diff harness.want harness.merged > harness.diff || { head -n 20 harness.diff; fail "harness: the child's output did not reach the pipe whole and ahead of its FAILED line"; }

# ── 3. The buffer is real: a signal loses it, a flush before the signal keeps it
# The handler calls only async-signal-safe functions and never fflush (R1), so
# what the buffer held when a signal ends the program is lost — the cost D8
# accepts — and an explicit Stdout.flush() is the author's tool against it.
cat > signal.blz <<'BLZ'
struct Node
    value: i64
    next: *Node
end

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    mut n: *Node = Node.alloc(&a)
    println("kept")
    Stdout.flush()?
    println("lost")
    const nx: *Node = n.next
    println(nx.value)
end
BLZ
build signal
rc=0
# (The braces send this shell's own "Segmentation fault" line to /dev/null with the rest.)
{ ./signal.exe > signal.out 2> /dev/null; } 2> /dev/null || rc=$?
[ "$rc" -eq 139 ] || fail "signal: exit status $rc, expected the signal's own (139)"
[ "$(cat signal.out)" = "kept" ] \
    || fail "signal: a pipe must hold exactly what was flushed before the signal (buffered output is lost, R70 D8), got: [$(cat signal.out)]"

echo "PASS api_test_stdout_buffering.sh"
