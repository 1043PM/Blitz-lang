#!/usr/bin/env bash
# A write to stdout that the OS refuses is an Error the program sees
# (R70 R2, #162): `Stdout.flush()`, `Stdout.writeBytes(...)` and the
# BufWriter calls over them return Result<void>. They used to drop fwrite's and
# fflush's result, so a program whose output never landed was byte-identical to
# one whose output did.
#
# /dev/full accepts every open and refuses every write with ENOSPC, so the
# refusal is deterministic:
#   1. println into the buffer, then `Stdout.flush()?`: the flush is where a
#      fully buffered stdout meets the refusal — "cannot flush stdout", and the
#      program exits non-zero through the `?` in main.
#   2. one `Stdout.writeBytes` larger than stdout's buffer: the stream writes
#      it through, the OS refuses, fwrite is short — "cannot write to stdout".
#   3. the same two programs on a pipe that reads: Ok, exit 0, output intact.
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="$REPO/build/blitzc"
[ -f "$REPO/build/blitzc.exe" ] && [ ! -f "$BLITZC" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
[ -f "$BLITZC" ] || fail "no compiler at $BLITZC"
. "$REPO/tools/unchecked.sh"
[ -w /dev/full ] || { blz_not_here "api_test_stdout_write_error.sh" "/dev/full"; }
BLITZC="$(cd -- "$(dirname -- "$BLITZC")" && pwd)/$(basename -- "$BLITZC")"
cd "$TMP" || fail "cannot cd to the scratch directory"
export BLITZ_HOME="$REPO"

build() {
    "$BLITZC" run "$1.blz" "$1.c" > "$1.fe" 2>&1 || { cat "$1.fe"; fail "$1: the front end rejected the program"; }
    gcc $BLZ_CSEM -I "$REPO/lib" "$1.c" -o "$1.exe" -O0 -lm -w || fail "$1: gcc rejected the program"
}

cat > flush.blz <<'BLZ'
fn main()
    println("kept")
    Stdout.flush()?
    println("after")
end
BLZ
build flush

cat > bigwrite.blz <<'BLZ'
fn main()
    mut a = Arena.new(1 << 20)
    defer a.destroy()
    mut sb = StringBuilder.new(&a, 1 << 18)
    for i in 0 .. 20000
        sb.append("0123456789\n")
    end
    const s: string = sb.build()
    Stdout.writeBytes(s.data, s.length)?
    println("after")
end
BLZ
build bigwrite

# ── 1. a refused flush is "cannot flush stdout", and main exits non-zero ──────
./flush.exe > /dev/full 2> flush.err
st=$?
[ "$st" -ne 0 ] || fail "flush: the program exited 0 although stdout refused the flush"
grep -q "cannot flush stdout" flush.err \
    || { cat flush.err; fail "flush: stderr does not name the refused flush"; }

# ── 2. a refused write is "cannot write to stdout" ───────────────────────────
./bigwrite.exe > /dev/full 2> bigwrite.err
st=$?
[ "$st" -ne 0 ] || fail "bigwrite: the program exited 0 although stdout refused the write"
grep -q "cannot write to stdout" bigwrite.err \
    || { cat bigwrite.err; fail "bigwrite: stderr does not name the refused write"; }

# ── 3. the same programs on a reader: Ok, and the output is intact ───────────
out="$(./flush.exe 2>flush_ok.err)" || { cat flush_ok.err; fail "flush: exited non-zero on a pipe that reads"; }
[ "$out" = "$(printf 'kept\nafter')" ] || { echo "$out"; fail "flush: output differs on a pipe that reads"; }
n="$(./bigwrite.exe 2>bigwrite_ok.err | wc -l)" || { cat bigwrite_ok.err; fail "bigwrite: exited non-zero on a pipe that reads"; }
[ "$n" -eq 20001 ] || fail "bigwrite: expected 20001 lines on a pipe that reads, got $n"

echo "ok: a refused stdout flush and a refused stdout write are each an Error the program sees"
