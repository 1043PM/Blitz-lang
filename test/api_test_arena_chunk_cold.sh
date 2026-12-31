#!/usr/bin/env bash
# A chunk reserved is not a chunk used (lib/preamble.h, _arena_grow_slow /
# __blitz_pool_trim): a program's page faults follow the memory it uses, not
# where its chunk boundaries fall.
#
# The defect this pins: an arena that grew while another held the warm chunk of
# its size mapped a cold one, and filled it to its end from the kernel though
# the warm one was back in the pool a moment later — where the next small take
# past the pool's bound then freed it whole. 3% more source put the self-compile
# on that side of a 100 MB boundary: +24,000 page faults, +22% (#1031).
#
# The oracle is one process's minor page faults and peak RSS (Linux getrusage
# of the child), with transparent huge pages off for the run, as the nightly
# benchmark runs. Each case is run twice, alike but for whether its last arena
# fills FILL more megabytes; the difference is what that fill faulted. Chunks
# are 40 MB: a mapping of its own in a release build.
#
#   move   an arena past its first chunk, 1 MB into a cold second one, goes on
#          in the warm chunk another arena gave back
#   trim   ... and still does after small takes put the pool over its bound:
#          the trim gives back what is over it, not the warm chunk
#   rank   a chunk filled by one arena and then barely used by another is still
#          the warm one: the next arena gets it, not one used a little more by
#          its last owner
#   over   the pages a trim owes go back: 24 MB of small chunks on top of a
#          filled 40 MB chunk the pool holds do not raise the peak RSS by them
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
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; FAILS=$((FAILS + 1)); }

# Page faults and resident pages are what this reads, as Linux counts them.
. "$REPO/tools/unchecked.sh"
if [ "$(uname -s)" != "Linux" ]; then blz_not_here "api_test_arena_chunk_cold.sh" "Linux, and this is $(uname -s)"; fi

cd "$TMP" || { echo "FAIL: cannot cd to the scratch directory"; exit 1; }

cat > cold.blz <<'EOF2'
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

// `grown` fills its first chunk and, while `other` holds the warm one, takes a
// second; then `other` is gone, and @over MB of small chunks are taken before
// `grown` fills @mb more.
fn grow_past(over: i64, mb: i64) -> i64
    mut grown = Arena.new(CHUNK)
    defer grown.destroy()
    mut total: i64 = fill(&grown, 39)
    mut other = Arena.new(CHUNK)
    total = total + fill(&other, 38)
    total = total + fill(&grown, 2)
    other.destroy()
    mut small = Arena.new(64 * 1024)
    defer small.destroy()
    total = total + fill(&small, over)
    return total + fill(&grown, mb)
end

// One chunk filled to 38 MB and then used for 1, one filled to 4: the next arena.
fn rank(mb: i64) -> i64
    mut hold = Arena.new(CHUNK)
    defer hold.destroy()
    mut hold2 = Arena.new(CHUNK)
    defer hold2.destroy()
    mut hot = Arena.new(CHUNK)
    mut total: i64 = fill(&hot, 38)
    hot.destroy()
    mut reused = Arena.new(CHUNK)
    total = total + fill(&reused, 1)
    mut tepid = Arena.new(CHUNK)
    total = total + fill(&tepid, 4)
    reused.destroy()
    tepid.destroy()
    mut next = Arena.new(CHUNK)
    defer next.destroy()
    return total + fill(&next, mb)
end

fn main()
    const kind: string = OS.getArg(ambient, 1)
    const mb: i64 = OS.getArg(ambient, 2).toInt() ?? 0
    if kind.eq("move") println(grow_past(0, mb))
    elif kind.eq("trim") println(grow_past(4, mb))
    elif kind.eq("rank") println(rank(mb))
    elif kind.eq("over") println(grow_past(mb, 0))
    else exit(2) end
end
EOF2

# measure <kind> <mb>: "<minor faults> <peak RSS in KB>" of one run, transparent huge pages off.
measure() {
    python3 -c 'import ctypes, resource, subprocess, sys
def thp_off():
    if ctypes.CDLL(None, use_errno=True).prctl(41, 1, 0, 0, 0) != 0: raise OSError("PR_SET_THP_DISABLE")
subprocess.run(sys.argv[1:], check=True, stdout=subprocess.DEVNULL, preexec_fn=thp_off)
u = resource.getrusage(resource.RUSAGE_CHILDREN)
print(u.ru_minflt, u.ru_maxrss)' ./cold "$1" "$2"
}
"$BLITZC" run cold.blz cold.c > cold.log 2>&1 || { fail "cold.blz did not compile" "$(cat cold.log)"; exit 1; }
gcc $BLZ_CSEM -I "$LIB" cold.c -o cold -lm -lpthread -w 2> cold.gcc || { fail "cold.c did not link" "$(cat cold.gcc)"; exit 1; }

# fill_faults <kind> <what a run over the limit did>: 24 more MB are 6,144
# pages; warm ones are in place already. A quarter of the pages is the line.
fill_faults() {
    local base full extra limit=$((24 * 256 / 4))
    base="$(measure "$1" 0)" && full="$(measure "$1" 24)" || { fail "$1: the program did not run"; return; }
    extra=$((${full% *} - ${base% *}))
    if [ "$extra" -lt "$limit" ]; then echo "api_test_arena_chunk_cold: $1: the 24 MB fill took $extra page faults (limit $limit)"
    else fail "$1: the 24 MB fill took $extra page faults (without it: ${base% *}, with it: ${full% *}), a warm chunk takes under $limit: $2"; fi
}
fill_faults move "the arena filled the cold chunk it had reserved, not the warm one the pool held"
fill_faults trim "a 4 MB trim gave the warm chunk back, or the arena did not go on in it"
fill_faults rank "the next arena got the chunk its last owner used most, not the one most of which is faulted in"

# The arenas' peak is the 79 MB reached before the first destroy; the 24 MB that
# follow take the place of what the pool then gives back, within 6 MB.
base="$(measure over 0)" && full="$(measure over 24)" || fail "over: the program did not run"
extra=$((${full#* } - ${base#* }))
if [ "$extra" -lt 6144 ]; then echo "api_test_arena_chunk_cold: over: 24 MB of small chunks raised the peak RSS by $extra KB (limit 6144)"
else fail "over: 24 MB of small chunks raised the peak RSS by $extra KB (without them: ${base#* }, with them: ${full#* }; limit 6144): the trim did not give the kept chunk's pages back"; fi

[ "$FAILS" -eq 0 ] || exit 1
