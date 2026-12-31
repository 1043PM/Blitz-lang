#!/usr/bin/env bash
# What the runtime does in programs that the lifetime checker refuses, or can't judge, on purpose: each file of
# test/ablated/ is a suite of `test` blocks, compiled with that family ablated (BLITZ_ABLATE) and run as any other. A
# block that is about a stop is a `test … stops` block. In test/ they would be refused; as `rejects` blocks the runtime's
# own answer would be asked by nothing.
#
# Each file is compiled once more with nothing ablated, and must be refused by L015, L021 or, where it writes `unkept(…)`, E_UNKEPT: one that isn't belongs in test/.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
. "$REPO/tools/cflags.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_ablated.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
ABLATE="L015,L018,L021,L001,L001-C,E_UNKEPT"
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && tail -8 <<< "$2"; FAILS=$((FAILS + 1)); }
export BLITZ_HOME="$REPO"
FILES=(
    "ablated/channel_made_by_a_woken_task.blz"
    "ablated/clone_dead_result.blz"
    "ablated/emitted_call_stops.blz"
    "ablated/interact_unkept_defer_word.blz"
    "ablated/interact_unkept_word.blz"
    "ablated/moved_arena_stops.blz"
    "ablated/ptr_tags_loops_through_pointers.blz"
    "ablated/ptr_tags_loops_word.blz"
    "ablated/ptr_tags_word.blz"
    "ablated/unkept_destroy_stops_word.blz"
    "ablated/unkept_kept_word.blz"
    "ablated/unkept_stops_word.blz"
    "ablated/unkept_word.blz"
)
n=0
for rel in "${FILES[@]}"; do
    f="$REPO/test/$rel"; name="$(basename "$f" .blz)"; n=$((n + 1))
    said="$("$BLITZC" run "$f" "$TMP/$name.whole.c" 2>&1)" && fail "$name: the lifetime checker accepts it: its blocks belong in test/"
    grep -qE '^L0(15|21): |: E_UNKEPT: ' <<< "$said" || fail "$name: refused, and not by L015, L021 or E_UNKEPT" "$said"
    if ! said="$(BLITZ_ABLATE="quiet,$ABLATE" "$BLITZC" run "$f" "$TMP/$name.c" $BLZ_CHECKED 2>&1)"; then
        fail "$name: the ablated build is refused" "$said"; continue
    fi
    if ! said="$(gcc $BLZ_CSEM $BLZ_CRETIRE -w -O0 -I "$REPO/lib" -I "$REPO/test/ablated" "$TMP/$name.c" -o "$TMP/$name" -lm -lpthread 2>&1)"; then
        fail "$name: gcc rejected it" "$said"; continue
    fi
    said="$(cd "$TMP" && timeout 120 "./$name" 2>&1)" || fail "$name: a block failed" "$(grep -E 'FAILED|result' <<< "$said")"
    grep -qE '^test result: ok\. [1-9]' <<< "$said" || fail "$name: no block ran" "$said"
done
[ "$n" -gt 0 ] || fail "test/ablated/ has no file"
[ "$FAILS" -eq 0 ] || { echo "$FAILS failure(s)"; exit 1; }
echo "ablated: $n files, every block as it says"
