#!/usr/bin/env bash
# Stdin_readLine returns a WHOLE line, whatever its length, or an Error (#399).
# It used to fgets into a buf_size buffer and return each buf_size - 1 prefix
# as a line of its own: one 40-byte line read with 16 came back as 15, 15, 10,
# all Ok, and a program counting or parsing lines was silently wrong.
#
#   1. a line longer than buf_size is one line, byte for byte;
#   2. `\n` and `\r\n` endings are stripped, an empty line is "", a last line
#      with no ending is still a line, and the end of input is the Error;
#   3. an embedded NUL is data, not the end of the line;
#   4. the arena keeps the line's length, not buf_size: 2,000 one-byte lines
#      read with buf_size 65536 stay far under the 128 MiB that N * buf_size
#      would have cost.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="${1:-$REPO/build/blitzc}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
export BLITZ_HOME="$REPO"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_readline.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
cd "$TMP" || exit 1

# The probe prints each line's length and whether every byte is the one the
# input used ('x'), then the arena's footprint. BUF is its buf_size.
cat > p.blz <<'B'
import "std/os.blz"

allow env, stdio

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    const buf: i64 = OS.getenv(&a, "BUF").toInt() ?? 16
    mut n: i64 = 0
    loop
        match Stdin.readLine(&a, buf)
            case Ok(line) =>
                n = n + 1
                const xs: i64 = line.count("x")
                if n <= 8 println(f"{line.length} {xs}") end
            case Error(e) =>
                println(f"end {e}")
                break
        end
    end
    println(f"lines {n}")
    println(f"footprint {a.footprint()}")
end
B
"$BLITZC" p.blz p.c > fe.log 2>&1 || fail "the front end rejected the probe" "$(cat fe.log)"
gcc $BLZ_CSEM -I "$REPO/lib" p.c -o p -O0 -lm -w 2> gcc.log || fail "gcc rejected the probe" "$(head -5 gcc.log)"

expect() { # expect <name> <file> <expected text>
    [ "$(cat "$2")" = "$3" ] || fail "$1" "$(printf 'expected:\n%s\ngot:\n%s' "$3" "$(cat "$2")")"
}

# 1. the issue's reproduction: one 40-byte line, buf_size 16.
python3 -c "print('x'*40)" | BUF=16 ./p | grep -v '^footprint' > o1.txt
expect "a 40-byte line read with buf_size 16 is one line" o1.txt "$(printf '40 40\nend EOF\nlines 1')"

# 2. endings, an empty line, a 100,000-byte line, a last line with no ending.
python3 -c "import sys; sys.stdout.write('x\n\n' + 'x'*100000 + '\r\n' + 'xxxx')" | BUF=16 ./p | grep -v '^footprint' > o2.txt
expect "endings, empty, long and unterminated lines" o2.txt "$(printf '1 1\n0 0\n100000 100000\n4 4\nend EOF\nlines 4')"

# 3. an embedded NUL is a byte of the line.
printf 'x\0x\n' | BUF=16 ./p | grep -v '^footprint' > o3.txt
expect "an embedded NUL is data" o3.txt "$(printf '3 2\nend EOF\nlines 1')"

# 4. the arena keeps each line's length, not buf_size.
python3 -c "print('x\n' * 1999 + 'x')" | BUF=65536 ./p > o4.txt
grep -qx 'lines 2000' o4.txt || fail "2,000 lines read" "$(tail -3 o4.txt)"
fp=$(sed -n 's/^footprint //p' o4.txt)
[ -n "$fp" ] && [ "$fp" -lt 4194304 ] || fail "2,000 lines read with buf_size 65536 kept ${fp:-?} bytes of arena (N * buf_size would be 131072000)"

echo "PASS api_test_stdin_readline.sh"
