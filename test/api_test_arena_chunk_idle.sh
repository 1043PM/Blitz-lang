#!/usr/bin/env bash
# What the pool keeps while a program idles is bounded by what its arenas hold
# (lib/preamble.h, __blitz_pool_trim / __BLZ_POOL_MAP_DIV): past half of it,
# the pool gives back pages of its mappings, and no more than what is past it.
#
# The defect this pins: the pool held up to as much again as the arenas held,
# so a program that ran a burst of large arenas and went idle with one 40 MB
# arena left kept 40 MB of the burst's pages resident for as long as it idled —
# 129.5 MiB idle where it used 64 (#1087's burst rows). And the other edge: a
# pool that gives back more than what is past the bound (a larger divisor)
# makes the next burst refault what it did not have to, which none of the other
# pool tests sees.
#
# The oracle is the program's resident set (Linux /proc/<pid>/status VmRSS),
# read while it waits on stdin after the burst, with transparent huge pages off
# for the run, as the nightly benchmark runs. The program is run twice, alike
# but for whether the burst runs; the difference is what the pool kept
# resident. Chunks are 40 MB: a mapping of its own in a release build.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
# BLZ_TEST_LIB: the runtime to compile against (the checkout's; a mutation run names another).
LIB="${BLZ_TEST_LIB:-$REPO/lib}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

# Resident pages are what this reads, as Linux counts them.
. "$REPO/tools/unchecked.sh"
if [ "$(uname -s)" != "Linux" ]; then blz_not_here "api_test_arena_chunk_idle.sh" "Linux, and this is $(uname -s)"; fi

cd "$TMP" || fail "cannot cd to the scratch directory"

cat > idle.blz <<'EOF2'
import "std/os.blz"

struct Cell
    a: i64
    b: i64
    c: i64
    d: i64
    e: i64
    f: i64
    g: i64
    h: i64
end

const CHUNK: i64 = 40 * 1024 * 1024
// The cells of 64 bytes in a megabyte.
const MB: i64 = 16384

// Write @mb megabytes of cells into @a, touching every page they cover.
fn fill(a: *Arena, mb: i64) -> i64
    mut sum: i64 = 0
    for i in 0 .. mb * MB
        mut cell: *Cell = Cell.alloc(a)
        cell.a = i
        sum = sum + cell.a % 7
    end
    return sum
end

// Two arenas alive at once, each filling a 40 MB chunk to 39 MB, destroyed:
// both chunks go back to the pool warm.
fn burst() -> i64
    mut one = Arena.new(CHUNK)
    mut two = Arena.new(CHUNK)
    mut total: i64 = fill(&one, 39) + fill(&two, 39)
    one.destroy()
    two.destroy()
    return total
end

fn main()
    // The arena the program still holds while it idles: 40 MB of chunk.
    mut held = Arena.new(CHUNK)
    defer held.destroy()
    mut total: i64 = fill(&held, 39)
    if OS.getArg(ambient, 1).eq("burst") total = total + burst() end
    eprintln("idle")
    const line: string = Stdin.readLine(ambient, 16) ?? ""
    println(total + line.length)
end
EOF2

"$BLITZC" run idle.blz idle.c > idle.log 2>&1 || fail "idle.blz did not compile" "$(cat idle.log)"
gcc $BLZ_CSEM -I "$LIB" idle.c -o idle -lm -lpthread -w 2> idle.gcc || fail "idle.c did not link" "$(cat idle.gcc)"

# resident <mode>: the program's VmRSS in KB while it idles, transparent huge pages off.
resident() {
    python3 -c 'import ctypes, subprocess, sys
def thp_off():
    if ctypes.CDLL(None, use_errno=True).prctl(41, 1, 0, 0, 0) != 0: raise OSError("PR_SET_THP_DISABLE")
p = subprocess.Popen(sys.argv[1:], stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, preexec_fn=thp_off)
if p.stderr.readline().strip() != b"idle": sys.exit("the program did not reach its idle point")
kb = [int(l.split()[1]) for l in open(f"/proc/{p.pid}/status") if l.startswith("VmRSS:")][0]
p.communicate(b"\n")
if p.returncode != 0: sys.exit(f"the program exited {p.returncode}")
print(kb)' ./idle "$1"
}

# The arenas hold one 40 MB chunk while the program idles, so the pool keeps
# resident half of it: 20 MB of the burst's 78 MB of warm pages, the peak
# leaving it room for more. A quarter of that either way is the line, as the
# other pool tests draw theirs.
bound=$((40 * 1024 / 2))
limit=$((bound + bound / 4))
floor=$((bound - bound / 4))
base="$(resident none)" && full="$(resident burst)" || fail "the program did not run"
extra=$((full - base))
said="the pool kept $extra KB resident (without the burst: $base KB, with it: $full KB; bound $bound, between $floor and $limit)"
if [ "$extra" -gt "$limit" ]; then fail "after the burst $said: what the pool keeps past half what the arenas hold was not given back"
elif [ "$extra" -lt "$floor" ]; then fail "after the burst $said: the pool gave back more than what is past half what the arenas hold"
else echo "api_test_arena_chunk_idle: after the burst the pool kept $extra KB resident (bound $bound, between $floor and $limit)"; fi
