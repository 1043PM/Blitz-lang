#!/usr/bin/env bash
# What one more call into the same table costs the lifetime model, in memory, has a bound.
#
# Each call may make the table's next buffer. While each buffer was an object of its own, every
# call was applied to all that were made before it, and a function of N inserts cost the square of
# N (#1865): 4,000 took 28 s and 1 GB. The calls that fill one container share one now (Lcm_runs,
# src/lc_model.blz), and 4,000 take 0.2 s and 66 MB. The model's gate holds the time of this
# shape and its sisters (many_in_a_row, tools/lc_model_gate.py).
#
# The oracle is the compiler's own minor page faults (Linux getrusage
# ru_minflt), with transparent huge pages off for the run (as the nightly
# benchmark runs), read off the compile of a body of 500 inserts and of one of
# 1,000: what 500 more call statements cost. With huge pages on, one fault
# brings in 4 KB or 2 MB, as the kernel has a huge page to give or not (#1350).
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

# Page faults are what this reads, and ru_minflt counts them on Linux.
. "$REPO/tools/unchecked.sh"
if [ "$(uname -s)" != "Linux" ]; then blz_not_here "api_test_walk_call_scratch.sh" "Linux, and this is $(uname -s)"; fi

cd "$TMP" || fail "cannot cd to the scratch directory"

# names<N>.blz: one body of N calls that each keep an operand in a local.
program() {
    {
        echo 'fn names(arena: *Arena) -> HashMap<string, i64>'
        echo '    mut t: HashMap<string, i64> = HashMap.new(arena, 64)'
        for i in $(seq 1 "$1"); do echo "    t.insert(\"N$i\", $i)"; done
        echo '    return t'
        echo 'end'
        echo
        echo 'fn main()'
        echo '    with arena(1 << 20) as a'
        echo '        const t: HashMap<string, i64> = names(a)'
        echo '        println(t.length)'
        echo '    end'
        echo 'end'
    } > "names$1.blz"
}

# faults <N>: the minor page faults of the compile of names<N>.blz, transparent huge pages off.
faults() {
    python3 -c 'import ctypes, resource, subprocess, sys
def thp_off():
    if ctypes.CDLL(None, use_errno=True).prctl(41, 1, 0, 0, 0) != 0: raise OSError("PR_SET_THP_DISABLE")
r = subprocess.run(sys.argv[1:], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, preexec_fn=thp_off)
if r.returncode != 0:
    sys.stderr.write(r.stderr)
    sys.exit(1)
print(resource.getrusage(resource.RUSAGE_CHILDREN).ru_minflt)' "$BLITZC" run "names$1.blz" "names$1.c"
}

program 500
program 1000
few="$(faults 500)" || fail "names500.blz did not compile"
many="$(faults 1000)" || fail "names1000.blz did not compile"
extra=$((many - few))

# 500 more calls: 1,461 more faults (16,440 before). The line is 1.3 times over that.
LIMIT=1900
if [ "$extra" -gt "$LIMIT" ]; then
    fail "500 more call statements cost the compiler $extra more page faults ($few for 500, $many for 1,000; limit $LIMIT): a call into a table costs the lifetime model more than it did (#1865)"
fi
echo "PASS: 500 more call statements cost $extra more page faults ($few -> $many; limit $LIMIT)"
