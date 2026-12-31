#!/usr/bin/env bash
# The chunks an arena gives back are the next arena's (lib/preamble.h,
# __blitz_chunk_take / __blitz_chunk_give): a scratch arena made, filled and
# destroyed once per item does not fault its memory in from the kernel again
# for every item.
#
# The defect this pins: a destroy handed every chunk to free(), the C allocator
# trimmed the top of its heap once that much was free, and the next arena grew
# it again — page by page, through the kernel. The compiler's own walk arena per
# function cost it twice the page faults of the compiler before it.
#
# The oracle is the process's minor page faults (Linux getrusage ru_minflt),
# with transparent huge pages off for the run (a fault then brings in one page,
# whatever the kernel has to give: #1350), read off the program run for 1 round
# and for 201: each round fills about 4 MB (1,024 pages) of a 64 KB-chunked
# arena. Reused, the 200 extra rounds fault a small fraction of one round's
# pages; handed back to the C allocator, they fault about 1,024 pages each, some
# 200,000 in all.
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
if [ "$(uname -s)" != "Linux" ]; then blz_not_here "api_test_arena_chunk_reuse.sh" "Linux, and this is $(uname -s)"; fi

cd "$TMP" || fail "cannot cd to the scratch directory"

# churn.blz with ROUNDS rounds.
program() {
    cat > "churn$1.blz" <<EOF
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

// One item's scratch arena: made, filled with about 4 MB, destroyed.
fn round_trip(seed: i64) -> i64
    mut scratch = Arena.new(64 * 1024)
    defer scratch.destroy()
    mut sum: i64 = 0
    for i in 0 .. 65536
        mut cell: *Cell = Cell.alloc(&scratch)
        cell.a = seed + i
        sum = sum + cell.a % 7
    end
    return sum
end

fn main()
    mut total: i64 = 0
    for r in 0 .. $1
        total = total + round_trip(r)
    end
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

for n in 1 201; do
    program "$n"
    "$BLITZC" run "churn$n.blz" "churn$n.c" > "churn$n.log" 2>&1 || fail "churn$n.blz did not compile" "$(cat "churn$n.log")"
    gcc $BLZ_CSEM -I "$LIB" "churn$n.c" -o "churn$n" -lm -w 2> "churn$n.gcc" || fail "churn$n.c did not link" "$(cat "churn$n.gcc")"
done

one="$(faults ./churn1)" || fail "churn1 did not run"
many="$(faults ./churn201)" || fail "churn201 did not run"
extra=$((many - one))
# A tenth of a round's 1,024 pages per extra round, at most: reuse faults a
# few hundred in all, a hand-back about 200,000.
limit=$((200 * 1024 / 10))
# EVIDENCE(memory-chunks-kept): 200 more scratch arenas take almost no new pages
[ "$extra" -lt "$limit" ] || fail "200 more rounds of a destroyed scratch arena took $extra page faults (1 round: $one, 201 rounds: $many); reused chunks take under $limit"
echo "api_test_arena_chunk_reuse: 200 more rounds took $extra page faults (1 round: $one; limit $limit)"
