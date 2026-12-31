#!/usr/bin/env bash
# What the compiler allocates does not grow with the length of the directory
# it runs in: a file is identified by its canonical path once, and every
# per-use question about it (is this name in this file's scope, is this file
# std/'s, what does a report call it) is answered without copying that path.
#
# The defect this pins (#728): the import-scope check, asked at every name the
# checker resolves, built `<file>\n<file>` keys and split a list of absolute
# paths for each use, and the std/ test concatenated the std/ directory for each
# declaration — 233,000 copies of the checkout's path in the self-compile, kept
# for the whole compile: 233 KB more memory for every character of the path,
# enough that moving the checkout by one character moved the compiler's memory
# across an arena chunk boundary.
#
# The oracle is the compiler's peak RSS (getrusage of the child) compiling the
# same program from two directories, one 400 characters longer than the other.
# The program makes 4,000 uses of names declared in a file it imports. Copying
# the path per use, the longer directory costs megabytes; identified once, the
# two runs are within page granularity of each other.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

# Peak RSS is read off getrusage, which reports it in KB on Linux.
. "$REPO/tools/unchecked.sh"
if [ "$(uname -s)" != "Linux" ]; then blz_not_here "api_test_path_independent_memory.sh" "Linux, and this is $(uname -s)"; fi

LONG="$TMP/$(printf 'p%.0s' $(seq 1 200))/$(printf 'q%.0s' $(seq 1 199))"
mkdir -p "$TMP/s" "$LONG" || fail "cannot make the two directories"

# The same program in both: helpers.blz declares, main.blz uses 4,000 times.
for d in "$TMP/s" "$LONG"; do
    {
        echo 'pub fn h(x: i64) -> i64'
        echo '    return x + 1'
        echo 'end'
    } > "$d/helpers.blz"
    {
        echo 'import "helpers.blz"'
        echo 'fn main()'
        echo '    mut t: i64 = 0'
        for i in $(seq 1 4000); do echo "    t = h(t)"; done
        echo '    println(t)'
        echo 'end'
    } > "$d/main.blz"
done

# rss <dir>: the compiler's peak RSS, in KB, compiling main.blz there, with
# transparent huge pages off for the run (as the nightly benchmark runs it):
# with them on, RSS moves in 2 MB steps, wider than what is measured here.
rss() {
    (cd "$1" && python3 -c 'import ctypes, resource, subprocess, sys
def thp_off():
    if ctypes.CDLL(None, use_errno=True).prctl(41, 1, 0, 0, 0) != 0: raise OSError("PR_SET_THP_DISABLE")
subprocess.run(sys.argv[1:], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, preexec_fn=thp_off)
print(resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss)' "$BLITZC" main.blz main.c)
}

short="$(rss "$TMP/s")" || fail "the program did not compile in the short directory"
long="$(rss "$LONG")" || fail "the program did not compile in the long directory"
extra=$((long - short))
# Copying the path per use, the longer directory cost 6.3 MB; the directory's
# own few spellings are kilobytes, and the two runs measure within 0.2 MB.
limit=1024
[ "$extra" -lt "$limit" ] || fail "compiling from a directory 400 characters longer took $extra KB more peak memory (short: $short KB, long: $long KB); a compile that does not copy the path per use takes under $limit KB more"
echo "api_test_path_independent_memory: the longer directory cost $extra KB (limit $limit)"
