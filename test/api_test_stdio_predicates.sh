#!/usr/bin/env bash
# The four standard-descriptor predicates perform `stdio` and answer
# `Result<bool>` (R70 D7, settled by their effect in #165 D4):
#
#   - a descriptor attached to a pipe or a file is Ok(false), to a terminal
#     Ok(true) — isatty's ENOTTY is an answer;
#   - a descriptor that is not open (EBADF) is an Error: the question has no
#     answer, and the `false` the bool version returned was a guess;
#   - Stdin_isEOF is Ok(true) at the end of input, Ok(false) before it, and an
#     Error when the last read FAILED instead (ferror): the bool version said
#     `false` there, so a reader looping until the end never ended.
#
# Each row runs one program with its standard descriptors arranged by the
# shell, and reads what each call answered off stderr (or a file, for the row
# that closes stderr).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="${1:-$REPO/build/blitzc}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
export BLITZ_HOME="$REPO"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_stdio_pred.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
cd "$TMP" || exit 1

cat > p.blz <<'B'
import "std/os.blz"

// The probe writes its answers to the file PRED_OUT names, under res/ (R73
// D1: a program that writes says where); it reads the standard streams' state
// and that name from its environment.
allow env, stdio, fs path("res/*")

fn show(arena: *Arena, name: string, r: Result<bool>) -> string
    if r.ok return f"{name}=ok:{r.value}\n" end
    return f"{name}=error:{r.error}\n"
end

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    const before: string = show(&a, "eof_before", Stdin.isEOF())
    const line: Result<string> = Stdin.readLine(&a, 256)
    mut read: string = "read=ok\n"
    if line.ok == false read = "read=error\n" end
    // A second read meets the end of a short input, or the failure again.
    const again: Result<string> = Stdin.readLine(&a, 256)
    mut text: string = before.concat(&a, read)
    text = text.concat(&a, show(&a, "eof_after", Stdin.isEOF()))
    text = text.concat(&a, show(&a, "stdin_tty", Stdin.isTTY()))
    text = text.concat(&a, show(&a, "stdout_tty", Stdout.isTTY()))
    text = text.concat(&a, show(&a, "stderr_tty", Stderr.isTTY()))
    if again.ok text = text.concat(&a, "again=ok\n") end
    const out: string = OS.getenv(&a, "PRED_OUT")
    _ = File.write(out, text)
end
B
"$BLITZC" p.blz p.c > fe.log 2>&1 || fail "the front end rejected the probe" "$(cat fe.log)"
gcc $BLZ_CSEM -I "$REPO/lib" p.c -o p -O0 -lm -w 2> gcc.log || fail "gcc rejected the probe" "$(head -5 gcc.log)"

# row <name> <expected line>... — the probe's answers after the shell set up its descriptors
has() { grep -qxF "$2" "$1" || fail "$1: no line \`$2\`" "$(cat "$1")"; }

# 1. stdin a one-line file, stdout and stderr files: every answer is a value.
mkdir -p res
printf 'one line\n' > in.txt
PRED_OUT=res/r1.txt ./p < in.txt > o1.txt 2> e1.txt
has res/r1.txt "eof_before=ok:false"
has res/r1.txt "read=ok"
has res/r1.txt "eof_after=ok:true"
has res/r1.txt "stdin_tty=ok:false"
has res/r1.txt "stdout_tty=ok:false"
has res/r1.txt "stderr_tty=ok:false"

# 2. stdin closed: isTTY cannot be answered (EBADF) — an Error, not `false`.
PRED_OUT=res/r2.txt ./p <&- > o2.txt 2> e2.txt
has res/r2.txt "stdin_tty=error:cannot tell whether stdin is a terminal: it is not open"
has res/r2.txt "stdout_tty=ok:false"

# 3. stdout and stderr closed: the same, for each of them.
PRED_OUT=res/r3.txt ./p < in.txt >&- 2>&-
has res/r3.txt "stdout_tty=error:cannot tell whether stdout is a terminal: it is not open"
has res/r3.txt "stderr_tty=error:cannot tell whether stderr is a terminal: it is not open"

# 4. stdin a directory: the read FAILS (EISDIR), which is not the end of
#    input — isEOF answers an Error, where the bool version answered false.
PRED_OUT=res/r4.txt ./p < "$TMP" > o4.txt 2> e4.txt
has res/r4.txt "read=error"
has res/r4.txt "eof_after=error:cannot read stdin: the last read failed"

echo "PASS api_test_stdio_predicates.sh"
