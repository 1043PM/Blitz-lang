#!/usr/bin/env bash
# Typing a method chain must stay LINEAR in its length.
#
# A chain link's type is read off the link below it — its return base, and
# separately its return type arguments — and each of those reads the next link
# down again. Without a per-node memo that is ~4 reads per link: a chain of
# generic receiver calls took 13 s to type at twelve links and never finished
# at sixteen, while every assertion in the suite stayed green, because nothing
# ever wrote a chain that long. So the gate is wall-clock over a chain long
# enough that the exponential walk cannot finish inside the budget.
#
# Measured on the dev machine: ~25 ms and 17.5 MB peak RSS for the 40-link
# fixture with the memo; without it the same file would need ~4^40 link reads.
# A generic body is typed again per instantiation (an instance walk), with a
# memo of its own; the last two fixtures hold that walk to the same budget.
# (Not literally linear: at 40/80/160/320 links an instance-walk chain costs
# 24/56/188/716 MB, about 4x per doubling — polynomial, where the walk without
# a memo was exponential and ran out of 3 GB by 13 links.)
# The 20 s budget sits far above the linear cost (a loaded machine does not
# flake) and unreachably far below the exponential one.
#
# MEMORY is bounded too, and that is not optional: the checker allocates into an
# arena it never frees, so the exponential walk is exponential in memory as
# well. Timed but uncapped, a probe of it filled the machine's RAM and the
# kernel's OOM killer took down other processes before `timeout` fired. The
# 1 GB address-space cap sits ~60x above the linear peak.
# EVIDENCE(ast-chains): other chains hundreds of links deep within a budget
set -euo pipefail
BLITZC="$1"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries

LINKS=40
BUDGET=20
MEM_KB=1048576
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

# `timeout` and the `ulimit -v` subshell are the enforcement: the exponential
# walk runs for hours, so a budget checked only after the run would hang the
# suite instead of failing it — or exhaust the machine first.
SUPERLINEAR="typing a chain has gone super-linear again; check that every read
      of a chain link's receiver goes through TC_receiver_canonical_type — the
      per-node memo of the template walk (value_ty) and of an instance walk
      (inst_type, keyed by TypeChecker.inst_walk)."
# check_chain <name> <what>: compile $TMP/<name>.blz under the budget and the
# cap, then run it and compare with $WANT.
check_chain() {
    local name="$1" what="$2" rc=0
    ( ulimit -v "$MEM_KB"; exec timeout "${BUDGET}s" "$BLITZC" "$TMP/$name.blz" "$TMP/$name.c" ) > "$TMP/$name.log" 2>&1 || rc=$?
    if [ "$rc" -eq 124 ]; then
        fail "a ${LINKS}-link $what was not typed within ${BUDGET}s — $SUPERLINEAR"
    fi
    if [ "$rc" -ne 0 ] && grep -qiE "OOM|out of memory|cannot allocate" "$TMP/$name.log"; then
        fail "a ${LINKS}-link $what ran out of its $((MEM_KB / 1024)) MB cap — $SUPERLINEAR"
    fi
    [ "$rc" -eq 0 ] || { cat "$TMP/$name.log"; fail "the front end rejected a ${LINKS}-link $what (exit $rc)"; }
    gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/$name.c" -o "$TMP/$name" -O0 -lm -w -lpthread || fail "gcc rejected the $what"
    local out
    out=$("$TMP/$name")
    [ "$out" = "$WANT" ] || fail "the $what printed '$out', want '$WANT'"
}

BOX='generic struct Box<T>
    v: T
end

generic fn Box_get<T>(b: *Box<T>) -> T
    return b.v
end

generic fn Box_wrap<T>(b: *Box<T>) -> Box<T>
    return Box<T> { v: b.v + b.v }
end
'
DBL='generic fn dbl<T>(x: T) -> T
    return x + x
end
'
# 3 doubled LINKS times, in i64 — 40 doublings of 3 still fits.
WANT=$((3 << LINKS))

# A chain of generic receiver calls, in a plain function. Unannotated, so the
# binding's C type is the chain's resolved type — the chain has to be typed all
# the way down, not merely accepted.
{
    printf '%s\nfn mk() -> Box<i64>\n    return Box<i64> { v: 3 }\nend\n\nfn main()\n' "$BOX"
    printf '    const b = mk()'
    for _ in $(seq "$LINKS"); do printf '.wrap()'; done
    printf '.get()\n    println(b)\nend\n'
} > "$TMP/chain.blz"
check_chain chain "generic chain"

# The same chain on a NUMERIC receiver: each link is a generic template the
# number binds (`n.dbl()` is `dbl<i64>`), and the link's type is that template's
# return with the receiver's binding substituted. It used to read the receiver's
# type twice per link without the memo — 2^n reads: 0.5 s at sixteen links, and
# a 2 GB address space exhausted at twenty.
{
    printf '%s\nfn main()\n    const n: i64 = 3\n' "$DBL"
    printf '    const b = n'
    for _ in $(seq "$LINKS"); do printf '.dbl()'; done
    printf '\n    println(b)\nend\n'
} > "$TMP/num.blz"
check_chain num "numeric receiver chain"

# Both chains again inside a GENERIC body, which is typed once per
# instantiation by an instance walk — where the template walk's memo
# (value_ty) is not read, because the instance's answer differs from it.
# Without a memo of its own, a 12-link numeric chain in `outer<i64>` took
# 2.1 GB and a 13-link one ran out of 3 GB; a 10-link container chain 0.9 GB.
{
    printf '%s\ngeneric fn outer<T>(x: T) -> i64\n    const n: i64 = 3\n' "$DBL"
    printf '    const b = n'
    for _ in $(seq "$LINKS"); do printf '.dbl()'; done
    printf '\n    return b\nend\n\nfn main()\n    println(outer<f64>(1.5))\nend\n'
} > "$TMP/inst_num.blz"
check_chain inst_num "numeric receiver chain in a generic instance"
{
    printf '%s\ngeneric fn outer<T>(x: T) -> T\n    mut b: Box<T> = Box<T> { v: x }\n' "$BOX"
    printf '    return b'
    for _ in $(seq "$LINKS"); do printf '.wrap()'; done
    printf '.get()\nend\n\nfn main()\n    println(outer<i64>(3))\nend\n'
} > "$TMP/inst_box.blz"
check_chain inst_box "generic chain in a generic instance"
exit 0
