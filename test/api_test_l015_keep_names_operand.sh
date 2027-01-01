#!/usr/bin/env bash
#
# L015 for a callee's keep names the operand whose value reaches the caller's
# memory, by the statement of the callee that stores it where that is known, or the call
# where nothing tells which one it is, and never another.
# `f` keeps in `out` what `tmp` holds, then fills `tmp` with memory it allocates
# through a handle read off the holder `c`; called in a loop, the second call
# leaves memory of the local arena in the caller's `out`. The memory was
# allocated through `c`, never handed in by it, so a message saying that 'c' was
# "handed to 'f' on 'out'" points the reader at a value that went nowhere, and
# one that says it of 'out' at the holder itself (LcText_handed).
#
# A `rejects` block asserts that a text is among the diagnostics
# (test/test_l015_keep_names_operand_rejects.blz pins it); it
# cannot assert that another is not, and the unfixed compiler printed both.
# This test asserts the absence.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="${1:-$REPO/build/blitzc}"
BLITZC="$(cd "$(dirname "$BLITZC")" && pwd)/$(basename "$BLITZC")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_keep_names.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -8 <<< "$2"; FAILS=$((FAILS + 1)); }

# write_program <file> <how f allocates> <f's first parameter> <the operand g hands>
write_program() {
    cat > "$1" <<EOF
struct Chk
    walk: *Arena
    n: i64
end
struct Pack
    s: string
end
fn f($3, tmp: *Pack, out: *Pack)
    out.s = tmp.s
    tmp.s = "x".concat($2, "!")
end
fn g(out: *Pack, keep: *Arena)
    mut a = Arena.new(4096)
    mut c: *Chk = Chk.alloc(keep)
    c.walk = &a
    const w: *Arena = &a
    mut tmp = Pack { s: "" }
    for i in 0 .. 2
        f($4, &tmp, out)
    end
    a.destroy()
end
fn main()
    mut k = Arena.new(4096)
    defer k.destroy()
    mut p = Pack { s: "" }
    g(&p, &k)
    println(p.s)
end
EOF
}

# check <label> <file> <the operand that must not be named>
check() {
    local out
    out="$(cd "$TMP" && BLITZ_HOME="$REPO" "$BLITZC" "$2" "$TMP/out.c" 2>&1)"
    if [ $? -eq 0 ]; then fail "$1: accepted, and it reads freed memory when run" "$out"; return; fi
    grep -qE "L015: ('tmp\.s', stored into 'out\.s' in 'f'|'tmp', handed to 'f' on 'out'|what \`f\(…\)\` leaves in memory the caller owns)" <<< "$out" \
        || fail "$1: no L015 names \`tmp\`, the operand that carries the memory, or the call" "$out"
    if grep -qE "L015: '($3|out)', handed to 'f'" <<< "$out"; then
        fail "$1: an L015 says that '$3' or 'out' was handed to 'f'; memory was allocated through the one, and kept in the other" "$out"
    fi
}

# The handle read off a holder (`.$*`), and the control: an arena operand
# (`.$`), which the reader always told apart.
write_program "$TMP/holder.blz" "c.walk" "c: *Chk" "c"
check "handle read off a holder" "$TMP/holder.blz" "c"
write_program "$TMP/arena.blz" "w" "w: *Arena" "w"
check "arena operand" "$TMP/arena.blz" "w"

if [ "$FAILS" -ne 0 ]; then
    echo "api_test_l015_keep_names_operand: $FAILS check(s) failed"
    exit 1
fi
echo "api_test_l015_keep_names_operand: PASS"
