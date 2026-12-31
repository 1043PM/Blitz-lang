#!/usr/bin/env bash
# Typing a field, subscript or variant-member chain must stay LINEAR in its depth.
#
# The type of `x.f` is read off the type of `x`, and every reading of the field
# — a union's payload, a Result field, a discriminant, a declared field
# with its owner's type arguments, a subscript's container and its buffer —
# takes that type from ONE resolution of `x` (TC_field_access_type,
# TC_index_recv). Two of those readings used to resolve `x` again on their own,
# so each link typed the link below it at least twice: `return b.next…` took
# 0.3 s at twenty links and did not finish at forty, `s.v[0].v[0]…` grew about
# 3.5x per link, and every assertion in the suite stayed green, because nothing
# ever wrote a chain that long.
#
# So the gate is wall-clock over chains far deeper than the exponential walk
# can type inside the budget: 2^200 link readings for the field chains, 3.5^200
# for the subscript chains. A subscript chain also gates the source renderer
# that names each subscript's site (ContractVerifier_expr_str), which rendered
# its container twice per `[]` and so doubled per link on its own. Measured on the dev machine with the fix: each fixture's
# front end takes 20-50 ms and 15-27 MB peak RSS; the compiler before it runs
# every one of them into the budget or the cap. The 20 s budget sits far above the linear cost (a
# loaded machine does not flake) and unreachably far below the exponential one;
# the 1 GB address-space cap keeps the exponential walk — which allocates into
# an arena it never frees — from taking the machine's memory before `timeout`
# fires.
#
# Each chain binds an UNANNOTATED name, so codegen declares it in the chain's
# resolved type: the chain has to be typed all the way down, not merely
# accepted. The ones that build a value run and print it.
# EVIDENCE(ast-chains): a chain of fields hundreds of links deep within a budget
set -euo pipefail
BLITZC="$1"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries

LINKS=200
BUDGET=20
MEM_KB=1048576
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

SUPERLINEAR="typing a chain has gone super-linear again; check that every reading
      of a field's receiver takes its type from the one resolution the field
      arm passes down (TC_field_access_type, TC_index_recv), never from the
      receiver expression a second time, and that the source renderer
      renders each operand once (ContractVerifier_expr_str)."
rep() { local i; for i in $(seq "$2"); do printf '%s' "$1"; done; }

# front <name> <what> <depth>: the front end under the budget and the cap.
front() {
    local name="$1" what="$2" depth="$3" rc=0
    ( ulimit -v "$MEM_KB"; exec timeout "${BUDGET}s" "$BLITZC" "$TMP/$name.blz" "$TMP/$name.c" ) > "$TMP/$name.log" 2>&1 || rc=$?
    if [ "$rc" -eq 124 ]; then
        fail "a ${depth}-link $what was not typed within ${BUDGET}s — $SUPERLINEAR"
    fi
    if [ "$rc" -ne 0 ] && grep -qiE "OOM|out of memory|cannot allocate" "$TMP/$name.log"; then
        fail "a ${depth}-link $what ran out of its $((MEM_KB / 1024)) MB cap — $SUPERLINEAR"
    fi
    [ "$rc" -eq 0 ] || { cat "$TMP/$name.log"; fail "the front end rejected a ${depth}-link $what (exit $rc)"; }
}
# run_chain <name> <what> <depth> <want>: compile, link, run, compare.
run_chain() {
    front "$1" "$2" "$3"
    gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/$1.c" -o "$TMP/$1" -O0 -lm -w -lpthread || fail "gcc rejected the $2"
    local out
    out=$("$TMP/$1")
    [ "$out" = "$4" ] || fail "the $2 printed '$out', want '$4'"
}
# refused <name> <what> <depth> <code>: refused with <code>, under the budget and
# the cap.
refused() {
    local rc=0
    ( ulimit -v "$MEM_KB"; exec timeout "${BUDGET}s" "$BLITZC" "$TMP/$1.blz" "$TMP/$1.c" ) > "$TMP/$1.log" 2>&1 || rc=$?
    [ "$rc" -ne 124 ] || fail "a $3-link $2 was not judged within ${BUDGET}s — $SUPERLINEAR"
    [ "$rc" -ne 0 ] || fail "a $3-link $2 was accepted, want $4"
    grep -q "$4" "$TMP/$1.log" || { cat "$TMP/$1.log"; fail "a $3-link $2 was refused without $4"; }
}
# c_chain <name> <what> <depth>: compile, and have gcc accept the C.
c_chain() {
    front "$1" "$2" "$3"
    gcc $BLZ_CSEM -I "$REPO/lib" -c "$TMP/$1.c" -o "$TMP/$1.o" -O0 -w || fail "gcc rejected the $2"
}

# A pointer field chain through a node that points at itself.
{
    printf 'struct B\n    next: *B\n    v: i64\nend\n\nfn main()\n    mut n = alloc B { v: 7 }\n    n.next = n\n'
    printf '    const c = n'; rep '.next' "$LINKS"; printf '\n    println(c.v)\nend\n'
} > "$TMP/field.blz"
run_chain field "field chain" "$LINKS" 7

# The same chain through `?.`.
{
    printf 'struct B\n    next: *B\n    v: i64\nend\n\nfn main()\n    mut n = alloc B { v: 7 }\n    n.next = n\n'
    printf '    const c = n'; rep '?.next' "$LINKS"; printf '\n    println(c.v)\nend\n'
} > "$TMP/opt.blz"
run_chain opt "optional field chain" "$LINKS" 7

# A GENERIC owner: each link's type substitutes the owner's type arguments,
# which are read off the receiver's resolved type.
{
    printf 'generic struct L<T>\n    next: *L<T>\n    v: T\nend\n\nfn main()\n    mut n = alloc L<i64> { v: 7 }\n    n.next = n\n'
    printf '    const c = n'; rep '.next' "$LINKS"; printf '\n    println(c.v)\nend\n'
} > "$TMP/generic.blz"
run_chain generic "generic field chain" "$LINKS" 7

# Field links between receiver calls: the method arm reads its receiver once too.
{
    printf 'struct B\n    next: *B\n    v: i64\nend\n\nfn B_nx(b: *B) -> *B\n    return b.next\nend\n\n'
    printf 'fn main()\n    mut n = alloc B { v: 7 }\n    n.next = n\n'
    printf '    const c = n'; rep '.nx().next' "$((LINKS / 2))"; printf '\n    println(c.v)\nend\n'
} > "$TMP/mixed.blz"
run_chain mixed "field and receiver-call chain" "$LINKS" 7

# A chain of a union's payload reads, `u.payload.A`: refused (E_UNION_PAYLOAD,
# read off the receiver's type), and as soon as an accepted chain is typed.
{
    printf 'union U\n    A(*U)\n    Z\nend\n\nfn f(u: *U) -> *U\n'
    printf '    const c = u'; rep '.payload.A' "$((LINKS / 2))"; printf '\n    return c\nend\n\nfn main()\nend\n'
} > "$TMP/payload.blz"
refused payload "payload read chain" "$LINKS" E_UNION_PAYLOAD

# A subscript of a field, and of a container's raw buffer: the subscripted
# field's type and whether it is a buffer come from one resolution of its owner.
{
    printf 'struct N\n    v: Vec<N>\n    x: i64\nend\n\nfn f(s: N) -> i64\n'
    printf '    const c = s'; rep '.v[0]' "$LINKS"; printf '\n    return c.x\nend\n\nfn main()\nend\n'
} > "$TMP/sub.blz"
c_chain sub "subscript-of-field chain" "$LINKS"
{
    printf 'struct N\n    v: Vec<N>\n    x: i64\nend\n\nfn f(s: N) -> i64\n'
    printf '    const c = raw(s'; rep '.v.data[0]' "$LINKS"; printf ')\n    return c.x\nend\n\nfn main()\nend\n'
} > "$TMP/buf.blz"
c_chain buf "buffer subscript chain" "$LINKS"
exit 0
