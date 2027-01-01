#!/usr/bin/env bash
# A pointer loaded from a field of a tracked binding (`h.buf[i]`) is checked
# once per straight line and not again while the field provably still holds
# what was checked (src/live_elide.blz, "FIELD LOADS"). This holds the two
# sides of that: the check IS left out where nothing can have changed the
# field, and it is NOT left out after anything that can.
#
# Each cell is one `probe` that dereferences `h.buf` twice. Between the two,
# the cell does one thing. `h.buf` starts valid; `stale` points into memory an
# `unkept` free released, so a second dereference that rests on the first's
# check reads freed memory silently, and one that checks stops.
#   covered   nothing between; a scalar stored through the pointer; a scalar
#             field of `h` assigned; a branch that changes the field and
#             RETURNS. The second dereference is the address alone
#             (`__BLZ_PM`), and the program prints its sum.
#   checked   the field assigned; the same field assigned through another
#             pointer to the struct; the struct overwritten whole; a call that
#             assigns it; a branch that assigns it and falls through; a loop
#             whose pass assigns it for the next. The second dereference
#             checks (`__BLZ_PD`), and the program stops naming the free.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
. "$REPO/tools/cflags.sh"
CC_EDIT="${BLZ_EDIT_CC:-gcc}"
. "$REPO/tools/unchecked.sh"
case "$(uname -s)/$(uname -m)" in
    Linux/x86_64|Linux/aarch64) ;;
    *) blz_not_here "api_test_ptr_tags_field_loads.sh" "Linux on x86-64 or AArch64, and this is $(uname -s)/$(uname -m)" ;;
esac
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_ptr_tags_fields.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
# (A program can't write `unkept`, E_UNKEPT. The compiler's own source still does, so what the runtime does for it is asked.)
export BLITZ_ABLATE=quiet,E_UNKEPT
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -12 <<< "$2"; FAILS=$((FAILS + 1)); }

python3 - "$TMP" <<'PY'
import os, sys
out = sys.argv[1]
HEAD = '''struct Hold
    buf: *i64
    n: i64
end

struct Keep
    p: *i64
end

fn set(k: *Keep, p: *i64)
    k.p = p
end

fn keep(k: *Keep, a: *Arena)
    mut b: *i64 = arenaAllocTyped(a, 2, i64)
    raw(b[0]) = 10
    raw(b[1]) = 20
    set(k, b)
end

fn fill(k: *Keep)
    mut sc = Arena.new(4096)
    defer unkept(sc.destroy())
    keep(k, &sc)
end

fn assign(o: *Hold, p: *i64)
    o.buf = p
end
'''
TAIL = '''
fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    mut good: *i64 = arenaAllocTyped(&a, 2, i64)
    raw(good[0]) = 3
    raw(good[1]) = 4
    mut h: *Hold = Hold.alloc(&a)
    h.buf = good
    mut k: Keep = Keep { p: null }
    fill(&k)
    println(probe(h, h, k.p))
end
'''
# name -> (covered?, body of `fn probe(h: *Hold, o: *Hold, stale: *i64) -> i64`)
CELLS = {
    "nothing":        (True,  "const first: i64 = raw(h.buf[0])\n    return first + raw(h.buf[1])"),
    "scalar_through": (True,  "const first: i64 = raw(h.buf[0])\n    raw(h.buf[0]) = 5\n    return first + raw(h.buf[1])"),
    "scalar_field":   (True,  "const first: i64 = raw(h.buf[0])\n    h.n = 9\n    return first + raw(h.buf[1])"),
    "exiting_branch": (True,  "const first: i64 = raw(h.buf[0])\n    if first == 0\n        h.buf = stale\n        return 0\n    end\n    return first + raw(h.buf[1])"),
    "field_assigned": (False, "const first: i64 = raw(h.buf[0])\n    h.buf = stale\n    return first + raw(h.buf[1])"),
    "other_pointer":  (False, "const first: i64 = raw(h.buf[0])\n    o.buf = stale\n    return first + raw(h.buf[1])"),
    "struct_whole":   (False, "const first: i64 = raw(h.buf[0])\n    raw(o[0]) = Hold { buf: stale, n: 0 }\n    return first + raw(h.buf[1])"),
    "call":           (False, "const first: i64 = raw(h.buf[0])\n    assign(o, stale)\n    return first + raw(h.buf[1])"),
    "branch":         (False, "const first: i64 = raw(h.buf[0])\n    if first == 3\n        h.buf = stale\n    end\n    return first + raw(h.buf[1])"),
    "loop":           (False, "mut total: i64 = 0\n    for i in 0 .. 2\n        total = total + raw(h.buf[0])\n        total = total + raw(h.buf[1])\n        h.buf = stale\n    end\n    return total"),
}
rows = []
for name, (covered, body) in CELLS.items():
    d = os.path.join(out, name)
    os.makedirs(d)
    open(os.path.join(d, "main.blz"), "w").write(HEAD + "\nfn probe(h: *Hold, o: *Hold, stale: *i64) -> i64\n    " + body + "\nend\n" + TAIL)
    rows.append(name + " " + ("covered" if covered else "checked"))
open(os.path.join(out, "cells.txt"), "w").write("\n".join(rows) + "\n")
PY

TAGS="-DBLITZ_UNKEPT_RETIRE=1 -DBLITZ_PTR_TAGS=1"
N=0
while read -r cell want; do
    N=$((N + 1))
    d="$TMP/$cell"
    if ! (cd "$d" && BLITZ_HOME="$REPO" "$BLITZC" main.blz "$d/main.c" --checked) > "$d/emit.log" 2>&1; then
        fail "$cell: did not compile" "$(cat "$d/emit.log")"; continue
    fi
    # The dereferences of h.buf in probe's body: how many are the address alone.
    body=$(awk '/^i64 __blitz_own_probe\(.*\) \{/{f=1} f{print} f&&/^}/{exit}' "$d/main.c")
    plain=$(grep -o '__BLZ_PM(__exact_pu_h->buf)' <<< "$body" | wc -l)
    checked=$(grep -o '__BLZ_PD(__exact_pu_h->buf)' <<< "$body" | wc -l)
    if [ "$want" = covered ]; then
        [ "$plain" -ge 1 ] || fail "$cell: no dereference of h.buf was left unchecked ($checked checked) — the rule covers nothing here" "$body"
    else
        [ "$plain" -eq 0 ] || fail "$cell: $plain dereference(s) of h.buf rest on a check the cell made void" "$body"
    fi
    if ! "$CC_EDIT" $BLZ_CSEM -w -O0 $TAGS -I "$REPO/lib" "$d/main.c" -o "$d/run" -lm -lpthread 2> "$d/cc.log"; then
        fail "$cell: $CC_EDIT rejected its C" "$(tail -5 "$d/cc.log")"; continue
    fi
    got=$("$d/run" 2> "$d/run.err"); rc=$?
    if [ "$want" = covered ]; then
        { [ "$rc" -eq 0 ] && [ "$got" = "7" ]; } || fail "$cell: printed '$got' (exit $rc), not 7" "$(cat "$d/run.err")"
    else
        { [ "$rc" -ne 0 ] && grep -qF "stale: memory freed by unkept(sc.destroy())" "$d/run.err"; } \
            || fail "$cell: the read through the changed field did not stop (exit $rc, printed '$got')" "$(cat "$d/run.err")"
    fi
done < "$TMP/cells.txt"

if [ "$FAILS" -ne 0 ]; then echo "$FAILS check(s) failed over $N cells"; exit 1; fi
echo "OK: $N cells — a pointer loaded from a field is checked once while the field provably holds it, and again after anything that can change it"
