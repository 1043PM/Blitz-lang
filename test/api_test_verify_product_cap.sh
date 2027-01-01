#!/usr/bin/env bash
# V004's product-space bound is decided BEFORE any product is formed.
#
# The compose BFS packs a joint state into one i64 using per-machine
# multipliers (the running product of state counts), and refuses a product
# over COMPOSE_THEORETICAL_HARD_CAP. That product used to be multiplied first
# and inspected afterwards (`<= 0 or > CAP`). Arithmetic wraps, so a product
# past i64 can land anywhere — the verdict was right on these inputs only
# because the wrapped values (100^10 -> 7766279631452241920) happened to stay
# above the cap. Each multiply is now bounded by `mulOverflows` first and a
# product past i64 saturates, so the message can state the real size.
#
# Rows: past i64 (10 x 100 states), past the cap but inside i64 (5 x 100),
# and exactly AT the cap (4 x 100 then 1 x 10 = 10^9), which must be admitted.
set -uo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="${1:?usage: api_test_verify_product_cap.sh <blitzc>}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

# fixture <file> <state-count>... — one chain machine per count, one compose.
fixture() {
    local out="$1"; shift
    local k=0 params=""
    : > "$out"
    for sc in "$@"; do
        {
            echo "machine M$k"
            for s in $(seq 0 $((sc - 1))); do
                if [ "$s" -eq $((sc - 1)) ]; then echo "    state S$s terminal"; else echo "    state S$s"; fi
            done
            for s in $(seq 0 $((sc - 2))); do echo "    on e$s: S$s -> S$((s + 1))"; done
            echo "end"
            echo
        } >> "$out"
        params="${params:+$params, }m$k: M$k"
        k=$((k + 1))
    done
    {
        echo "compose Big($params)"
        echo "    invariant not (m0.S0 and m0.S1)"
        echo "end"
    } >> "$out"
}

fixture "$TMP/past_i64.blz" 100 100 100 100 100 100 100 100 100 100
OUT=$("$BLITZC" verify "$TMP/past_i64.blz" 2>&1)
grep -qF "compose product space of more than 9223372036854775807 joint states exceeds the hard cap" <<< "$OUT" \
    || fail "a product past i64 must be refused as such: $OUT"

fixture "$TMP/past_cap.blz" 100 100 100 100 100
OUT=$("$BLITZC" verify "$TMP/past_cap.blz" 2>&1)
grep -qF "compose product space of 10000000000 joint states exceeds the hard cap of 1000000000" <<< "$OUT" \
    || fail "a product past the cap must be refused with its exact size: $OUT"

fixture "$TMP/at_cap.blz" 100 100 100 100 10
OUT=$("$BLITZC" verify "$TMP/at_cap.blz" --verify-limit=1000 2>&1)
grep -q "exceeds the hard cap" <<< "$OUT" && fail "a product exactly AT the cap must be admitted: $OUT"
grep -q "V004-PARTIAL" <<< "$OUT" || fail "the at-cap compose should explore (partially, under the limit): $OUT"
exit 0
