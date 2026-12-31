#!/usr/bin/env bash
# A list the parser reads up to its closing token ends at a token it does not
# read: the program is refused, and the compiler comes back. A machine event's
# parameter list did not (it ran for ever, with no message), so every list is
# asked here under a time limit, which a `rejects` block cannot set.
#
# Rows: each list, with each kind of token that does not belong in it. The
# `fn` row is the control: it ended before the fix too.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_list_ends.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1

lists=(
    'machine J\n    state A\n    on go(@@): A -> A\nend\n'
    'machine J\n    state A\n    on go(n: i64@@): A -> A\nend\n'
    'machine J\n    state A\n    on go(n: i64, @@): A -> A\nend\n'
    'machine J\n    state A\n    on go(n: i64 @@'
    'fn f(n: i64 @@)\nend\n'
    'fn f(g: fn(i64 @@))\nend\n'
    'protocol P\n    fn m(n: i64 @@)\nend\n'
    'machine M\n    state A\nend\ncompose C(a: M @@)\nend\n'
    'generic fn f<T @@>(a: T)\nend\n'
    'fn main()\n    f(1 @@)\nend\n'
    'struct S\n    x: i64\nend\nfn main()\n    const s = S { x: 1 @@ }\nend\n'
    'fn main()\n    const { x @@ } = s\nend\n'
    '@derive(Equal @@)\nstruct S\n    x: i64\nend\n'
    '@doc(purpose: "a" @@)\nfn f()\nend\n'
    '@extern(header: "math.h" @@)\nfn cos(x: f64) -> f64\n'
    '@path(a @@)\nfn f(a: string)\nend\n'
    'test "t" cases [1 @@]\nend\n'
)
tokens=(':' '5' '"s"' '.' '=' '[' '{' '->' 'if' 'store' 'x y')

n=0
for list in "${lists[@]}"; do
    for token in "${tokens[@]}"; do
        printf '%b' "${list/@@/$token}" > list.blz
        out="$(timeout 60 "$BLITZC" run list.blz list.c 2>&1)"
        rc=$?
        if [ "$rc" != 0 ] && [ "$rc" != 1 ]; then
            echo "FAIL: exit $rc (124: the time limit) on"
            cat list.blz
            printf '%s\n' "$out" | tail -5
            exit 1
        fi
        n=$((n + 1))
    done
done
echo "PASS: $n programs, each refused or compiled"
