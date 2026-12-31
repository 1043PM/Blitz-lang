#!/usr/bin/env bash
# What a type's member paths cost follows the paths that are kept, not the
# square of the depth. A chain of 1,000 structs, each holding the next by value,
# with a string at its end, in a `Vec`: listing the paths of each type wrote a
# new string at every level into the memory of the whole analysis, 5·d³/6 bytes
# in all, and the compile held 1 GB (#2083). Only whether there is a path, or
# how many Arenas there are, is asked of most types, and no path is written for
# that; where two Arenas make paths of their own, what the walk writes is given
# back with the type.
#
# The oracle is the compile under a cap on its address space.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
N=1000
CAP=300000   # KB

# chain <file> <members of the last struct>
chain() {
    {
        printf 'struct S%d\n%b\nend\n' "$N" "$2"
        for ((i = N - 1; i >= 0; i--)); do printf 'struct S%d\n    next: S%d\nend\n' "$i" $((i + 1)); done
        printf 'fn main()\n    mut a = Arena.new(1024)\n    defer a.destroy()\n    mut s: S0 = S0 { }\n'
        printf '    mut v: Vec<S0> = Vec.new(&a, 4)\n    v.push(s)\n    println(v.length)\nend\n'
    } > "$TMP/$1.blz"
}

# compile <name>
compile() {
    local out rc
    out="$( (ulimit -v "$CAP"; cd "$TMP" && "$BLITZC" run "$1.blz" "$1.c") 2>&1)"; rc=$?
    [ "$rc" -eq 0 ] && return
    echo "FAIL: $1: exit $rc under a cap of $CAP KB"; head -3 <<< "$out" | cut -c1-300; exit 1
}

chain string '    x: i64\n    name: string'
compile string
echo "OK: a chain of $N structs compiled under $CAP KB"
