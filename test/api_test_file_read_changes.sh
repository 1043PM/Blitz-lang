#!/usr/bin/env bash
#
# File.read answers with one text of the file, whatever another process does to it between the stat, the open and the read:
# a file that grew, shrank or was replaced is read as it is once it is open, never a piece of one and never half of another.
# The size that the system gives is a hint and not the end: a file of /proc says 0 (#2002), one that is written meanwhile an
# old one, and one that never ends is an Error.
# The other process is a preloaded open and read, so each case happens every time. The program is built uncontained: what the
# preloaded calls write isn't the program's to write.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
. "$REPO/tools/unchecked.sh"
[ "$(uname -s)" = Linux ] || { blz_not_here "api_test_file_read_changes.sh" "Linux, and this is $(uname -s)"; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_file_read.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
# shellcheck source=/dev/null
. "$REPO/tools/cflags.sh"
cat > "$TMP/other.c" <<'C'
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <unistd.h>
static int is(const char* what) { const char* r = getenv("OTHER"); return r != NULL && strcmp(r, what) == 0; }
static void put(const char* path, int how, long n, char c) {
    const int fd = (int)syscall(SYS_openat, AT_FDCWD, path, how | O_WRONLY | O_CREAT, 0644);
    for (; n > 0; n--) if (syscall(SYS_write, fd, &c, 1) != 1) abort();
    close(fd);
}
static int target = -1, reads;
// A file of /proc: whoever asks is told 0.
static int told(int r, struct stat* st) { if (r == 0 && S_ISREG(st->st_mode) && getenv("SAYS_0") != NULL) st->st_size = 0; return r; }
int stat(const char* path, struct stat* st) { return told((int)syscall(SYS_newfstatat, AT_FDCWD, path, st, 0), st); }
int stat64(const char* path, struct stat64* st) { return stat(path, (struct stat*)st); }
int fstat(int fd, struct stat* st) { return told((int)syscall(SYS_newfstatat, fd, "", st, 0x1000), st); }
int fstat64(int fd, struct stat64* st) { return fstat(fd, (struct stat*)st); }
int open(const char* path, int flags, ...) {
    const int mine = strcmp(path, "t") == 0;
    if (mine && is("one more")) put(path, O_APPEND, 1, 'b');
    if (mine && is("more")) put(path, O_APPEND, 7000, 'b');
    if (mine && is("less") && truncate(path, 10) != 0) abort();
    if (mine && is("nothing") && truncate(path, 0) != 0) abort();
    if (mine && is("a longer one")) { put("t2", O_TRUNC, 9000, 'c'); rename("t2", "t"); }
    if (mine && is("a shorter one")) { put("t2", O_TRUNC, 30, 'c'); rename("t2", "t"); }
    const int fd = (int)syscall(SYS_openat, AT_FDCWD, path, flags, 0644);
    if (mine) target = fd;
    return fd;
}
int open64(const char* path, int flags, ...) { return open(path, flags); }
ssize_t read(int fd, void* p, size_t n) {
    if (fd == target && fd >= 0) {
        reads++;
        if (is("a signal") && reads == 1) { errno = EINTR; return -1; }
        if (is("a bad disk")) { errno = EIO; return -1; }
        if (is("short reads") && n > 100) n = 100;
        if (is("more at each read") && reads <= 3) put("t", O_APPEND, 5000, 'b');
        // (/proc/kmsg says so only to a descriptor that doesn't wait.)
        if (is("no end") && reads == 3) { errno = fcntl(fd, F_GETFL) & O_NONBLOCK ? EAGAIN : EIO; return -1; }
        if (is("a signal later") && reads == 2) { errno = EINTR; return -1; }
        if (is("a bad disk later") && reads == 2) { errno = EIO; return -1; }
    }
    return syscall(SYS_read, fd, p, n);
}
C
cat > "$TMP/p.blz" <<'BLZ'
fn main() performs stdio, fs
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const r = File.read(&arena, "t")
    if not r.ok
        println(r.error)
        return
    end
    const t = r.value
    println(f"{t.length}: a {t.count("a")}, b {t.count("b")}, c {t.count("c")}")
    // What the read took beyond the text goes back to the arena.
    if arena.footprint() > t.length * 4 + 65536 println(f"it holds {arena.footprint()} bytes for them") end
end
BLZ
cd "$REPO" || exit 1
BLITZ_HOME="$REPO" "$BLITZC" run "$TMP/p.blz" "$TMP/p.c" > "$TMP/log" 2>&1 || { cat "$TMP/log"; echo "FAIL: the program doesn't compile"; exit 1; }
# shellcheck disable=SC2086
gcc $BLZ_CSEM -DBLITZ_UNCONTAINED -O1 -w -I "$REPO/lib" "$TMP/p.c" -o "$TMP/p" -lm -lpthread || { echo "FAIL: gcc"; exit 1; }
gcc -shared -fPIC -O1 -w "$TMP/other.c" -o "$TMP/other.so" || { echo "FAIL: gcc, the preloaded calls"; exit 1; }   # cflags: not Blitz-emitted C
cd "$TMP" || exit 1
bad=0 asked=0
ask() {   # <bytes there> <what the other does> <the answer>
    rm -f t; head -c "$1" /dev/zero | tr '\0' a > t
    local got; got="$(OTHER="$2" LD_PRELOAD="$TMP/other.so" ./p 2>&1)"
    asked=$((asked + 1))
    [ "$got" = "$3" ] || { echo "FAIL: $1 bytes, then $2: '$got', not '$3'"; bad=1; }
}
ask 0     "-"             "0: a 0, b 0, c 0"
ask 0     "one more"      "1: a 0, b 1, c 0"
ask 0     "more"          "7000: a 0, b 7000, c 0"
ask 0     "a longer one"  "9000: a 0, b 0, c 9000"
ask 5000  "-"             "5000: a 5000, b 0, c 0"
ask 5000  "one more"      "5001: a 5000, b 1, c 0"
ask 5000  "more"          "12000: a 5000, b 7000, c 0"
ask 5000  "less"          "10: a 10, b 0, c 0"
ask 5000  "nothing"       "0: a 0, b 0, c 0"
ask 5000  "a longer one"  "9000: a 0, b 0, c 9000"
ask 5000  "a shorter one" "30: a 0, b 0, c 30"
ask 5000  "a signal"      "5000: a 5000, b 0, c 0"
ask 5000  "short reads"   "5000: a 5000, b 0, c 0"
ask 5000  "a bad disk"    "cannot read 't': Input/output error"
ask 5000  "more at each read" "20000: a 5000, b 15000, c 0"
ask 5000  "a signal later"    "5000: a 5000, b 0, c 0"
export SAYS_0=1
for n in 0 1 4095 4096 4097 8191 8192 8193 100000; do
    ask "$n" "-"           "$n: a $n, b 0, c 0"
    ask "$n" "a signal"    "$n: a $n, b 0, c 0"
    ask "$n" "short reads" "$n: a $n, b 0, c 0"
done
ask 5000  "more"              "12000: a 5000, b 7000, c 0"
ask 5000  "more at each read" "20000: a 5000, b 15000, c 0"
ask 5000  "less"              "10: a 10, b 0, c 0"
ask 5000  "a bad disk"        "cannot read 't': Input/output error"
ask 5000  "a bad disk later"  "cannot read 't': Input/output error"
ask 50000 "no end"            "cannot read 't': it has no end: what reads it waits for more"
unset SAYS_0
# What is there and gives no text says why, and never "".
gives() {   # <state> <the answer>
    local got; asked=$((asked + 1))
    got="$(timeout 20 ./p 2>&1)"
    [ "$got" = "$2" ] || { echo "FAIL: $1: '$got', not '$2'"; bad=1; }
}
rm -f t;                        gives "missing"       "cannot open 't': No such file or directory"
mkdir t;                        gives "a folder"      "cannot read 't': Is a directory"
rm -r t; mkfifo t;              gives "a named pipe"  "cannot read 't': not a regular file"
rm t
if [ "$(id -u)" != 0 ]; then
    printf a > t; chmod 000 t;  gives "unreadable"    "cannot open 't': Permission denied"
    rm -f t
fi
# Another process holds a lease on the file (a file server does): the open waits until it lets go, also under a grant that
# narrows it. And the caller's own descriptor of the file keeps its flags.
{ printf 'allow fs path("held/**")\nallow stdio\n'; sed 's|"t"|"held/t"|; s| performs stdio, fs||' p.blz; } > held.blz
BLITZ_HOME="$REPO" "$BLITZC" run held.blz held.c > log 2>&1 || { cat log; echo "FAIL: the program with a grant doesn't compile"; exit 1; }
# shellcheck disable=SC2086
gcc $BLZ_CSEM -O1 -w -I "$REPO/lib" held.c -o heldp -lm -lpthread || { echo "FAIL: gcc"; exit 1; }
mkdir held; ln -s held/t t
python3 - <<'PY' || bad=1
import fcntl, os, signal, subprocess, sys
wrong = 0
def said(program, **how):
    try: return subprocess.run([program], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=20, **how).stdout.strip()
    except subprocess.TimeoutExpired: return "it waits for ever"
for program in "./p", "./heldp":
    for before, wrote in ("", ""), ("", "bbbbbbb"), ("aaa", "bbbb"):
        with open("held/t", "w") as f: f.write(before)
        fd = os.open("held/t", os.O_RDWR | os.O_APPEND)
        def let_go(*_):
            os.write(fd, wrote.encode()); fcntl.fcntl(fd, fcntl.F_SETLEASE, fcntl.F_UNLCK)
        signal.signal(signal.SIGIO, let_go)
        try: fcntl.fcntl(fd, fcntl.F_SETLEASE, fcntl.F_WRLCK)
        except OSError as e:
            print("not asked: this file system gives no lease:", e); sys.exit(wrong)
        got, want = said(program), f"{len(before + wrote)}: a {len(before)}, b {len(wrote)}, c 0"
        if got != want: print(f"FAIL: {program}, a file of {len(before)} bytes that another holds: '{got}', not '{want}'"); wrong = 1
        os.close(fd)
os.remove("t"); os.symlink("/dev/stdin", "t")
open("held/t", "w").close(); fd = os.open("held/t", os.O_RDONLY); flags = fcntl.fcntl(fd, fcntl.F_GETFL)
got = said("./p", stdin=fd)
if got != "0: a 0, b 0, c 0" or fcntl.fcntl(fd, fcntl.F_GETFL) != flags: print(f"FAIL: the caller's own empty file: '{got}', its flags {flags} and then {fcntl.fcntl(fd, fcntl.F_GETFL)}"); wrong = 1
sys.exit(wrong)
PY
asked=$((asked + 7)); rm -r t held
# The files themselves: through a path, and through a grant that names one. Such a file is the kernel's to change at any time (a
# module or a BPF program that loads is a line of /proc/kallsyms, and it can go again), so no second reading of it says what the
# program should have got. What the system gave THIS program does: each read of it writes that to descriptor 9 as well, and its
# length to 8. The answer is all of it, and the last read gave 0, which is the end.
cat > given.c <<'C'
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <sys/syscall.h>
#include <unistd.h>
ssize_t read(int fd, void* p, size_t n) {
    const ssize_t got = syscall(SYS_read, fd, p, n);
    for (ssize_t at = 0; at < got;) {
        const ssize_t w = write(9, (char*)p + at, got - at);
        if (w <= 0) abort();
        at += w;
    }
    dprintf(8, "%zd\n", got);
    return got;
}
C
gcc -shared -fPIC -O1 -w given.c -o given.so || { echo "FAIL: gcc, the read that tells"; exit 1; }   # cflags: not Blitz-emitted C
cat > whole.blz <<'BLZ'
allow fs path("/proc/**")
allow fs path("/sys/**")
allow stdio
fn main()
    print(File.read(ambient, "FILE")?)
end
BLZ
there=0
for f in /proc/version /proc/devices /proc/kallsyms /sys/kernel/mm/transparent_hugepage/enabled; do
    [ -r "$f" ] && sha256sum < "$f" > /dev/null || continue
    there=$((there + 1)) asked=$((asked + 1))
    sed "s|FILE|$f|" whole.blz > w.blz
    BLITZ_HOME="$REPO" "$BLITZC" run w.blz w.c > log 2>&1 || { cat log; echo "FAIL: $f: the program doesn't compile"; exit 1; }
    # shellcheck disable=SC2086
    gcc $BLZ_CSEM -O1 -w -I "$REPO/lib" w.c -o w -lm -lpthread || { echo "FAIL: gcc"; exit 1; }
    LD_PRELOAD="$TMP/given.so" ./w > got 9> given 8> lengths; rc=$?
    if [ "$rc" != 0 ] || [ ! -s given ]; then echo "FAIL: $f: exit $rc, $(wc -c < given) bytes given: $(head -c 200 got)"; bad=1
    elif [ "$(tail -n 1 lengths)" != 0 ]; then echo "FAIL: $f: the program stopped before the end, its last read gave $(tail -n 1 lengths)"; bad=1
    elif ! cmp given got; then echo "FAIL: $f is not what the system gave, $(wc -c < given) bytes in $(wc -l < lengths) reads, and $(wc -c < got) told"; bad=1; fi
done
[ "$there" -gt 0 ] || { echo "FAIL: this system has none of the files of /proc that the test reads"; bad=1; }
[ "$bad" = 0 ] && echo "PASS: $asked reads of a file that another changes"
exit "$bad"
