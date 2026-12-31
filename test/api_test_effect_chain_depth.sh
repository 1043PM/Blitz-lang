#!/usr/bin/env bash
# Effect inference reaches its fixpoint whatever the depth of the call chain.
#
# A chain g0 -> g1 -> ... -> g{N-1} whose last link reads a file: every link
# performs fs. Inference used to stop after a fixed 32 rounds, and with the
# callers declared ABOVE their callees each round carried the effect one link
# up — so from depth 34 a function that reached fs was reported pure, by E001
# (a `performs`-pure root calling it compiled) and by `graph query effects`.
# Both orders, at depths well past the old cap, must give the same answer.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="$1"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_effect_chain.XXXXXX")
trap 'rm -rf "$DIR"' EXIT

# gen <depth> <down|up> <pure-root 0|1> <out>
gen() {
    local n="$1" order="$2" pure="$3" out="$4" i perf
    local -a fns=()
    for ((i = 0; i < n; i++)); do
        perf=""
        if [ "$i" -eq 0 ] && [ "$pure" = 1 ]; then perf=" performs"; fi
        if [ "$i" -eq $((n - 1)) ]; then
            fns+=("fn g$i(a: *Arena) -> i64$perf
    const r = File.read(a, \"data.txt\")
    return r.value.length
end
")
        else
            fns+=("fn g$i(a: *Arena) -> i64$perf
    return g$((i + 1))(a)
end
")
        fi
    done
    : > "$out"
    if [ "$order" = down ]; then
        for ((i = 0; i < n; i++)); do printf '%s\n' "${fns[$i]}" >> "$out"; done
    else
        for ((i = n - 1; i >= 0; i--)); do printf '%s\n' "${fns[$i]}" >> "$out"; done
    fi
    printf 'fn main()\n    mut arena = Arena.new(1024)\n    defer arena.destroy()\n    println(g0(&arena))\nend\n' >> "$out"
}

fail=0
for n in 33 34 200 2000; do
    for order in down up; do
        gen "$n" "$order" 1 "$DIR/pure.blz"
        rc=0
        out=$("$BLITZC" run "$DIR/pure.blz" "$DIR/pure.c" 2>&1) || rc=$?
        if [ "$rc" -eq 0 ] || ! grep -q "E001: Function 'g0' calls 'g1' which performs 'fs'" <<< "$out"; then
            echo "FAIL: depth $n ($order): a performs-pure g0 reaching fs through the chain was not E001"
            fail=1
        fi
        gen "$n" "$order" 0 "$DIR/open.blz"
        q=$("$BLITZC" graph query "$DIR/open.blz" effects g0 2>&1 || true)
        if ! grep -q '"fs"' <<< "$q"; then
            echo "FAIL: depth $n ($order): graph query effects g0 does not report fs: $q"
            fail=1
        fi
    done
done
exit "$fail"
