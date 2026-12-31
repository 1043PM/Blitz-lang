#!/usr/bin/env bash
# The chunks the pool keeps are reused warmest first and freed coldest first
# (lib/preamble.h, __blitz_chunk_give / __blitz_pool_trim): of two kept chunks
# of one capacity, the one whose pages its last arena already faulted in is the
# one the next arena of that capacity gets.
#
# The defect this pins: a bin was last-in-first-out, so a trim freed the chunk
# given back most recently. Give back a cold chunk and then a hot one — the
# order the compiler's lifetime checker gives back its scratch arena and its
# working arena — and the trim that follows freed the hot one: the next arena
# faulted in, from the kernel, pages the pool had just thrown away. In the
# self-compile that was 19,000 page faults (+17%), turning on whether the
# compiler's next 100 MB chunk was taken before or after that trim (#728).
#
# The oracle is the process's minor page faults (Linux getrusage ru_minflt),
# with transparent huge pages off for the run (as the nightly benchmark runs),
# so a fault is one 4 KB page. The program is run twice, alike but for whether
# the last arena fills 12 MB of the chunk it was given; the difference is what
# that fill faulted. On the hot chunk it faults almost nothing; on the cold one
# about 2,800 pages.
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

# Page faults are what this reads, and ru_minflt counts them on Linux.
. "$REPO/tools/unchecked.sh"
if [ "$(uname -s)" != "Linux" ]; then blz_not_here "api_test_arena_chunk_warm.sh" "Linux, and this is $(uname -s)"; fi

cd "$TMP" || fail "cannot cd to the scratch directory"

# warm<FILL>.blz: the last arena fills FILL cells of 64 bytes.
program() {
    cat > "warm$1.blz" <<EOF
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

const CHUNK: i64 = 16 * 1024 * 1024

// Write @n cells of 64 bytes into @a, touching every page they cover.
fn fill(a: *Arena, n: i64) -> i64
    mut sum: i64 = 0
    for i in 0 .. n
        mut cell: *Cell = Cell.alloc(a)
        cell.a = i
        sum = sum + cell.a % 7
    end
    return sum
end

// Made, filled with @n cells, destroyed: its chunks go back to the pool.
fn scratch(n: i64) -> i64
    mut s = Arena.new(64 * 1024)
    defer s.destroy()
    return fill(&s, n)
end

fn main()
    mut total: i64 = 0
    // Two chunks the whole run holds, so the pool keeps what it is given.
    mut keep = Arena.new(CHUNK)
    defer keep.destroy()
    total = total + fill(&keep, 393216)
    // A cold chunk (1 MB of it touched) and a hot one (15 MB), given back in
    // that order: the hot one last.
    mut cold = Arena.new(CHUNK)
    total = total + fill(&cold, 16384)
    mut hot = Arena.new(CHUNK)
    total = total + fill(&hot, 245760)
    cold.destroy()
    hot.destroy()
    // 2 MB of small chunks given back put the pool over its bounds: one of the
    // two 16 MB chunks is freed.
    total = total + scratch(32768)
    // The next arena of that capacity gets the one kept.
    mut next = Arena.new(CHUNK)
    defer next.destroy()
    total = total + fill(&next, $1)
    println(total)
end
EOF
}

# faults <binary>: the minor page faults of one run, transparent huge pages off.
faults() {
    python3 -c 'import ctypes, resource, subprocess, sys
def thp_off():
    if ctypes.CDLL(None, use_errno=True).prctl(41, 1, 0, 0, 0) != 0: raise OSError("PR_SET_THP_DISABLE")
subprocess.run(sys.argv[1:], check=True, stdout=subprocess.DEVNULL, preexec_fn=thp_off)
print(resource.getrusage(resource.RUSAGE_CHILDREN).ru_minflt)' "$1"
}

# 196,608 cells are 12 MB.
for n in 0 196608; do
    program "$n"
    "$BLITZC" run "warm$n.blz" "warm$n.c" > "warm$n.log" 2>&1 || fail "warm$n.blz did not compile" "$(cat "warm$n.log")"
    gcc $BLZ_CSEM -I "$LIB" "warm$n.c" -o "warm$n" -lm -w 2> "warm$n.gcc" || fail "warm$n.c did not link" "$(cat "warm$n.gcc")"
done

base="$(faults ./warm0)" || fail "warm0 did not run"
full="$(faults ./warm196608)" || fail "warm196608 did not run"
extra=$((full - base))
# 12 MB is 3,072 pages; the hot chunk has all of them already, the cold one a
# 1 MB prefix. A quarter of the pages is the line between the two.
limit=$((3072 / 4))
[ "$extra" -lt "$limit" ] || fail "filling 12 MB of a reused 16 MB chunk took $extra page faults (without the fill: $base, with it: $full): the pool gave back the cold chunk, not the hot one; a warm reuse takes under $limit"
echo "api_test_arena_chunk_warm: the 12 MB fill took $extra page faults (limit $limit)"
