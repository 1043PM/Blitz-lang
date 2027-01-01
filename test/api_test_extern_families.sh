#!/usr/bin/env bash
# A program's own `@extern` binding asks the kernel what its declaration
# performs (#564). The seccomp allowlist an entry installs is the union of the
# families its leaves declare; a std/ leaf declares them beside its C body
# (`__BLZ_SYS_<leaf>`), but a binding's C is the program's, so its families are
# read off its declared row: for each effect, the families the runtime's own
# leaves of that effect declare (`__BLZ_SC_EFFECT_<effect>`, lib/preamble.h,
# derived and checked by tools/lint_contain_leaves.sh). Before, they came from
# its `@path` marks alone, and a binding that does `net`, `sync`, `time` or
# `stdio` through its own C got ENOSYS from the call it was granted.
#
# One row per effect whose leaves declare a family — each binding makes one
# call of that family and prints 0 when the kernel answered it:
#   net   — socket + bind on the loopback
#   sync  — a thread started and joined
#   time  — a nanosleep
#   stdio — isatty on stdin, answered ENOTTY (25) rather than ENOSYS (38)
#   fs    — the table carries fs's reading families; a binding with no `@path`
#           that opens a file is refused by Landlock (EACCES, 13), as its
#           printed grant says (`files: none`): a binding reaches a file
#           through a `@path` parameter, which api_test_extern_path_grant.sh runs
#   proc  — the table carries proc's families (the spawner's), and the
#           binding's own fork stays refused: a program starts a program only
#           through the spawner, which checks its `exec(...)` grant
# Controls: a binding that performs only `unsafe` and sleeps is still refused
# (an effect it does not declare is not its), a std/ leaf beside a binding keeps
# its own `__BLZ_SYS_`, and a `test` block's table reads the same declaration.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="${1:-$REPO/build/blitzc}"
BLITZC="$(cd "$(dirname "$BLITZC")" && pwd)/$(basename "$BLITZC")"
. "$REPO/tools/unchecked.sh"
[ "$(uname -s)" = Linux ] || { blz_not_here "api_test_extern_families.sh" "Linux, and this is $(uname -s)"; }
WORK=$(mktemp -d "${TMPDIR:-/tmp}/blitz_extern_families.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
fail() { echo "FAIL: $1"; if [ $# -gt 1 ]; then echo "$2"; fi; exit 1; }

cat > "$WORK/x.h" <<'C'
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <pthread.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>
// Each answers 0 when the kernel did what it was asked, else the errno.
static inline int blzx_net(void) {
    int s = socket(AF_INET, SOCK_STREAM, 0);
    if (s < 0) return errno;
    struct sockaddr_in a = { 0 };
    a.sin_family = AF_INET;
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    int r = bind(s, (struct sockaddr*)&a, sizeof a) == 0 ? 0 : errno;
    close(s);
    return r;
}
static void* blzx_body(void* p) { return p; }
static inline int blzx_thread(void) {
    pthread_t t;
    int r = pthread_create(&t, NULL, blzx_body, NULL);
    if (r != 0) return r;
    return pthread_join(t, NULL);
}
static inline int blzx_nap(void) {
    struct timespec d = { 0, 1000000 };
    return nanosleep(&d, NULL) == 0 ? 0 : errno;
}
static inline int blzx_tty(void) {
    errno = 0;
    return isatty(0) ? 0 : errno;
}
static inline int blzx_open(void) {
    int fd = open("main.blz", O_RDONLY);
    if (fd < 0) return errno;
    close(fd);
    return 0;
}
static inline int blzx_fork(void) {
    pid_t p = fork();
    if (p == 0) _exit(0);
    return p < 0 ? errno : 0;
}
C

# row <name> <symbol> <effects> [extra main line] [import]: a program whose
# main calls the binding `probe` and prints what it answered.
row() {
    mkdir -p "$WORK/$1"
    cp "$WORK/x.h" "$WORK/$1/"
    cat > "$WORK/$1/main.blz" <<B
${5:-}
@extern(header: "x.h", symbol: "$2")
fn probe() -> i32 performs $3
end

fn main() performs $3
    println(probe())
    ${4:-}
end
B
}
# run <name>: `blz run` from the program's directory, with stdin not a terminal.
run() {
    (cd "$WORK/$1" && "$REPO/blitz.sh" run main.blz < /dev/null 2>&1)
}
# emit <name>: the grant table the compiler writes for it.
emit() {
    (cd "$WORK/$1" && BLITZ_HOME="$REPO" "$BLITZC" main.blz out.c > /dev/null 2>&1) || fail "$1: the compiler rejected it"
    grep -m1 '__blitz_contain_main = ' "$WORK/$1/out.c"
}
expect() { # name want
    local out; out=$(run "$1") || fail "$1: blz run failed" "$out"
    [ "$(tail -1 <<< "$out")" = "$2" ] || fail "$1: the binding's call got $(tail -1 <<< "$out"), not $2" "$out"
}

row net blzx_net "unsafe, net"
row sync blzx_thread "unsafe, sync"
row time blzx_nap "unsafe, time"
row stdio blzx_tty "unsafe, stdio"
row fs blzx_open "unsafe, fs"
row proc blzx_fork "unsafe, proc"
row control blzx_nap "unsafe"
row mixed blzx_net "unsafe, net, time" "Time.sleepMillis(1)" 'import "std/concurrency.blz"'

# 1. Each effect's families reach the table, and the binding's call is answered.
for e in net sync time stdio proc; do
    T=$(emit "$e")
    grep -qF "__BLZ_SC_EFFECT_$e | " <<< "$T" || fail "$e: the table does not carry the binding's $e families" "$T"
done
T=$(emit fs)
grep -qF "__BLZ_SC_EFFECT_fs_READ | " <<< "$T" || fail "fs: a binding not marked @writes does not get fs's read families" "$T"
expect net 0
expect sync 0
expect time 0
expect stdio 25
expect fs 13

# 2. proc: the spawner's families, and the binding's own fork still refused.
expect proc 38

# 3. Controls. An effect the binding does not declare is not its.
T=$(emit control)
# `unsafe` is an effect like any other; its families are none.
grep -qF "__BLZ_SC_EFFECT_unsafe | " <<< "$T" || fail "control: the binding's row is read" "$T"
OTHERS=$(grep -oE "__BLZ_SC_EFFECT_[a-z_]+" <<< "$T" | grep -vx "__BLZ_SC_EFFECT_unsafe" || true)
[ -z "$OTHERS" ] || fail "control: a binding performing only unsafe got another effect's families" "$T"
expect control 38
# A std/ leaf beside a binding keeps its own declaration.
T=$(emit mixed)
for e in net time; do grep -qF "__BLZ_SC_EFFECT_$e | " <<< "$T" || fail "mixed: the binding's $e" "$T"; done
grep -qF "__BLZ_SYS_Time_sleepMillis" <<< "$T" || fail "mixed: the std/ leaf lost its own families" "$T"
expect mixed 0

# 4. A test block's table reads the same declaration.
mkdir -p "$WORK/tst"
cp "$WORK/x.h" "$WORK/tst/"
cat > "$WORK/tst/main.blz" <<'B'
@extern(header: "x.h", symbol: "blzx_net")
fn probe() -> i32 performs unsafe, net
end

test "a net binding is answered under its test block's grant" performs unsafe, net
    assertEq(probe(), 0)?
end
B
OUT=$(cd "$WORK/tst" && "$REPO/blitz.sh" test main.blz 2>&1) || fail "the test block's net binding was refused" "$OUT"

echo "PASS: an @extern binding's system-call families are those of the effects it declares"
