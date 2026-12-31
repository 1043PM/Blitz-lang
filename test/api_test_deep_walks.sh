#!/usr/bin/env bash
# fanout-worker: heavy — 3000 declarations a row: the compiler holds 1.7 GB on the generic chain
# A walk whose depth grows with the number of declarations keeps its path in
# the arena: it must not take stack for each one. Every row here is a program of
# 3,000 declarations, each naming the next, compiled with 512 KB of stack; a
# walk that recurses once per declaration runs out of it (#1832). A walk that
# follows the syntax may recurse, the nesting being bounded (E_NEST_DEPTH).
# Not here (DEBT(walks-on-the-stack), ROADMAP.md): the walks a deep type meets
# as a channel's, as what a `spawn` copies and as what C is handed, and a chain
# of closure-taking functions that each wrap the closure they are given.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
# DEEP_ROWS=<name> ... runs only those rows.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_deep_walks.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1

N=3000
STACK_KB=512

# each FIRST LAST LINE: LINE for every i from FIRST to LAST, `@i` the number and
# `@j` the next one.
each() {
    awk -v a="$1" -v b="$2" -v line="$3" 'BEGIN {
        for (i = a; i <= b; i++) { s = line; gsub(/@i/, i, s); gsub(/@j/, i + 1, s); print s }
    }'
}
main_one() { printf 'fn main()\n    println(1)\nend\n'; }

row_calls() {
    each 0 $((N - 1)) $'fn w@i(x: i64) -> i64\n    return w@j(x)\nend'
    printf 'fn w%d(x: i64) -> i64\n    return x\nend\nfn main()\n    println(w0(1))\nend\n' $N
}
# Each calls the next, whose `match` may do nothing: none of them ends, and the last line runs (#2203).
row_calls_of_a_match() {
    each 0 $((N - 1)) $'fn w@i(p: *i64)\n    w@j(p)\nend'
    printf 'fn w%d(p: *i64)\n    match p\n        case null => exit(3)\n        case _ =>\n    end\nend\nfn main()\n    mut n: i64 = 3\n    w0(&n)\n    println(n)\nend\n' $N
}
row_ring() {
    each 0 $((N - 2)) $'fn w@i(x: i64) -> i64\n    if x == 0 return 0 end\n    return w@j(x - 1)\nend'
    printf 'fn w%d(x: i64) -> i64\n    if x == 0 return 0 end\n    return w0(x - 1)\nend\nfn main()\n    println(w0(1))\nend\n' $((N - 1))
}
row_arenas() {
    each 0 $((N - 1)) $'fn w@i(a: *Arena) -> string\n    return w@j(a)\nend'
    printf 'fn w%d(a: *Arena) -> string\n    return String.fromInt(a, 1)\nend\nfn main()\n    println(w0(ambient))\nend\n' $N
}
row_contracts() {
    each 0 $((N - 1)) $'fn w@i(x: i64) -> i64\n    require x > 0\n    return w@j(x)\nend'
    printf 'fn w%d(x: i64) -> i64\n    require x > 0\n    return x\nend\nfn main()\n    println(w0(1))\nend\n' $N
}
row_generic_fns() {
    each 0 $((N - 1)) $'generic fn w@i<T>(x: T) -> T\n    return w@j<T>(x)\nend'
    printf 'generic fn w%d<T>(x: T) -> T\n    return x\nend\nfn main()\n    println(w0<i64>(1))\nend\n' $N
}
row_cleanups() {
    each 0 $((N - 1)) $'fn w@i(a: *Arena)\n    defer w@j(a)\nend'
    printf 'fn w%d(a: *Arena)\n    a.reset()\nend\nfn main()\n    mut a = Arena.new(1024)\n    defer a.destroy()\n    w0(&a)\nend\n' $N
}
row_closure_calls() {
    each 0 $((N - 1)) $'fn w@i(x: i64) -> i64\n    return use(fn(y: i64) -> i64 return w@j(y) + 0 end, x)\nend'
    printf 'fn w%d(x: i64) -> i64\n    return x\nend\nfn use(f: fn(i64) -> i64, x: i64) -> i64\n    return f(x)\nend\nfn main()\n    println(w0(1))\nend\n' $N
}
row_struct_values() {
    printf 'struct S%d\n    x: i64\nend\n' $N
    for ((i = N - 1; i >= 0; i--)); do printf 'struct S%d\n    next: S%d\nend\n' $i $((i + 1)); done
    main_one
}
row_struct_values_forward() {
    each 0 $((N - 1)) $'struct S@i\n    next: S@j\nend'
    printf 'struct S%d\n    x: i64\nend\n' $N
    main_one
}
row_struct_pointers() {
    each 0 $((N - 1)) $'struct S@i\n    next: *S@j\nend'
    printf 'struct S%d\n    x: i64\nend\n' $N
    main_one
}
row_struct_built() {
    printf 'struct S%d\n    x: i64\nend\n' $N
    for ((i = N - 1; i >= 0; i--)); do printf 'struct S%d\n    next: S%d\nend\n' $i $((i + 1)); done
    printf 'fn main()\n    const s = S0 { }\n    println(1)\nend\n'
}
# A value of the deepest type, passed, returned, written and given to a generic.
# (Not in a `Vec`: the memory that takes grows with the square of the chain or
# worse, and ends the compile long before its stack does.)
row_struct_used() {
    printf 'struct S%d\n    x: i64\n    name: string\nend\n' $N
    for ((i = N - 1; i >= 0; i--)); do printf 'struct S%d\n    next: S%d\nend\n' $i $((i + 1)); done
    printf 'fn take(s: S0) -> S0\n    return s\nend\nfn poke(s: *S0)\n    mut n: S1 = s.next\n    s.next = n\nend\n'
    printf 'generic fn id<T>(x: T) -> T\n    return x\nend\n'
    printf 'fn main()\n    mut s: S0 = S0 { }\n    s = take(s)\n    poke(&s)\n    s = id<S0>(s)\n    println(1)\nend\n'
}
row_struct_invariant() {
    printf 'struct S%d\n    x: i64\n    invariant x >= 0\nend\n' $N
    for ((i = N - 1; i >= 0; i--)); do printf 'struct S%d\n    next: S%d\nend\n' $i $((i + 1)); done
    printf 'fn main()\n    const s = S0 { }\n    println(1)\nend\n'
}
row_generic_structs() {
    each 0 $((N - 1)) $'generic struct G@i<T>\n    next: G@j<T>\nend'
    printf 'generic struct G%d<T>\n    x: T\nend\nfn take(g: G0<i64>)\nend\n' $N
    main_one
}
row_unions() {
    each 0 $((N - 1)) $'union U@i\n    V(U@j)\n    Z\nend'
    printf 'union U%d\n    V(i64)\n    Z\nend\n' $N
    main_one
}
row_union_built() {
    printf 'union U%d\n    V(i64)\n    Z\nend\n' $N
    for ((i = N - 1; i >= 0; i--)); do printf 'union U%d\n    V(U%d)\n    Z\nend\n' $i $((i + 1)); done
    printf 'fn main()\n    const u = U0.Z\n    println(1)\nend\n'
}
row_protocols() {
    each 0 $((N - 1)) $'struct S@i\n    x: i64\nend\nprotocol P@i\n    fn m@i(self: *Self) -> i64\nend\nimplement P@i for S@i\n    fn m@i(self: *S@i) -> i64\n        const s = S@j { x: self.x }\n        return s.m@j()\n    end\nend'
    printf 'struct S%d\n    x: i64\nend\nprotocol P%d\n    fn m%d(self: *Self) -> i64\nend\nimplement P%d for S%d\n    fn m%d(self: *S%d) -> i64\n        return self.x\n    end\nend\n' $N $N $N $N $N $N $N
    main_one
}
row_consts() {
    each 0 $((N - 1)) 'const C@i: i64 = C@j + 0'
    printf 'const C%d: i64 = 1\nfn main()\n    println(C0)\nend\n' $N
}
row_consts_unary() {
    each 0 $((N - 1)) 'const C@i = -C@j'
    printf 'const C%d = 1\nfn main()\n    println(C0)\nend\n' $N
}

# A chain of files, each importing the next: every one private names of its own,
# a `pub` function the importer calls, and a generic name the importer uses.
row_imports() {
    local i
    for ((i = 0; i < N; i++)); do
        printf 'import "m%d.blz"\npub fn g%d() -> i64\n    return g%d()\nend\n' $((i + 1)) $i $((i + 1)) > "m$i.blz"
    done
    printf 'pub fn g%d() -> i64\n    return 1\nend\n' $N > "m$N.blz"
    printf 'import "m0.blz"\nfn main()\n    println(g0())\nend\n'
}

# The same chain closed into a ring, and one in which each file's type holds the
# next file's and passes a value of it on.
row_imports_ring() {
    row_imports
    printf 'import "m0.blz"\npub fn g%d() -> i64\n    return 1\nend\nfn back() -> i64\n    return g0()\nend\n' $N > "m$N.blz"
}
row_imports_types() {
    local i
    for ((i = 0; i < N; i++)); do
        printf 'import "t%d.blz"\npub struct T%d\n    next: T%d\nend\npub const C%d: i64 = C%d\n' $((i + 1)) $i $((i + 1)) $i $((i + 1)) > "t$i.blz"
    done
    printf 'pub struct T%d\n    x: i64\nend\npub const C%d: i64 = 1\n' $N $N > "t$N.blz"
    printf 'import "t0.blz"\nfn main()\n    mut v: T0 = T0 { }\n    println(C0)\nend\n'
}

rows=(calls calls_of_a_match ring arenas contracts generic_fns cleanups closure_calls
    struct_values struct_values_forward struct_pointers struct_built struct_used struct_invariant
    generic_structs unions union_built protocols consts consts_unary
    imports imports_ring imports_types)
[ -n "${DEEP_ROWS:-}" ] && read -r -a rows <<<"$DEEP_ROWS"

fails=0
for row in "${rows[@]}"; do
    "row_$row" > "$row.blz"
    out="$( (ulimit -s $STACK_KB && timeout 120 "$BLITZC" run "$row.blz" "$row.c") 2>&1 )"
    rc=$?
    if [ "$rc" != 0 ]; then
        echo "FAIL $row: exit $rc (139: out of stack; 124: the time limit) $(printf '%s' "$out" | head -1 | cut -c1-150)"
        fails=$((fails + 1))
    fi
done
[ "$fails" = 0 ] || exit 1
echo "PASS: ${#rows[@]} shapes of $N declarations in $STACK_KB KB of stack"
