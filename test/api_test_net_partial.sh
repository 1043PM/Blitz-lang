#!/usr/bin/env bash
#
# A message over a socket goes whole, however few bytes each call moves, and what it costs in memory is its own length and
# not that times the number of calls (#1219): what is left to send is a view, and what each receive brings is read beside
# the caller's arena. The socket is one whose send and recv are preloaded to move at most 1000 bytes, or to fail midway.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
[ "$(uname -s)" = Linux ] || { . "$REPO/tools/unchecked.sh"; blz_not_here "api_test_net_partial.sh" "Linux, whose calls it preloads, and this is $(uname -s)"; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_net_partial.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
# shellcheck source=/dev/null
. "$REPO/tools/cflags.sh"
cat > "$TMP/few.c" <<'C'
#define _GNU_SOURCE
#include <errno.h>
#include <stdlib.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <unistd.h>
static long few(const char* name) { const char* s = getenv(name); return s == NULL ? 0 : atol(s); }
ssize_t send(int fd, const void* p, size_t n, int flags) {
    static long calls;
    if (few("SEND_FAILS") > 0 && ++calls == few("SEND_FAILS")) { errno = ECONNRESET; return -1; }
    if (few("SEND") > 0 && n > (size_t)few("SEND")) n = (size_t)few("SEND");
    return syscall(SYS_sendto, fd, p, n, flags, NULL, 0);
}
ssize_t recv(int fd, void* p, size_t n, int flags) {
    if (few("RECV") > 0 && n > (size_t)few("RECV")) n = (size_t)few("RECV");
    return syscall(SYS_recvfrom, fd, p, n, flags, NULL, NULL);
}
C
cat > "$TMP/p.blz" <<'BLZ'
import "std/net.blz"

const SIZE: i64 = 400000

fn body(a: *Arena) -> string
    mut sb = StringBuilder.new(a, SIZE + 1)
    for i in 0 .. SIZE / 10
        sb.append(f"{1000000000 + i}")
    end
    return sb.build()
end

fn serve(listener: i64) -> Result<void> performs net
    const conn: i64 = Net.accept(listener)?
    mut own = Arena.new(1048576)
    defer own.destroy()
    const text: string = body(&own)
    const before: i64 = own.footprint()
    const sent: Result<void> = Net.sendAll(&own, conn, "head\r\n\r\n".concat(&own, text))
    if const Error(e) = sent println(f"send: {e}") end
    if own.footprint() - before > 2 * SIZE println(f"sending holds {own.footprint() - before} bytes") end
    return Net.close(conn)
end

fn main() performs net, sync, stdio
    const listener: i64 = Net.socket()?
    Net.bind(listener, "127.0.0.1", 0)?
    Net.listen(listener, 5)?
    spawn(ambient) serve(listener)
    const sock: i64 = Net.connect("127.0.0.1", Net.localPort(listener)?)?
    mut own = Arena.new(1048576)
    defer own.destroy()
    const head: string = Net.recvUntil(&own, sock, "\r\n\r\n", 4096)?
    const got: Result<string> = Net.recvExactly(&own, sock, SIZE)
    const held: i64 = own.footprint()
    match got
        case Ok(text) =>
            if not text.eq(body(ambient)) or not head.eq("head\r\n\r\n") println(f"{head.length} and {text.length} bytes, not the ones sent") end
            println(f"{text.length} bytes")
        case Error(NetError.Closed) => println("cut: Closed")
        case Error(e) => println(e)
    end
    if held > 5 * SIZE println(f"receiving holds {held} bytes") end
    // A length that the peer announced and never sends takes no room.
    mut small = Arena.new(4096)
    defer small.destroy()
    if (Net.recvExactly(&small, sock, 1099511627776)).ok println("a TiB came") end
    if small.footprint() > 1048576 println(f"a TiB announced holds {small.footprint()} bytes") end
    Net.close(sock)?
    Net.close(listener)?
end
BLZ
cd "$REPO" || exit 1
BLITZ_HOME="$REPO" "$BLITZC" run "$TMP/p.blz" "$TMP/p.c" > "$TMP/log" 2>&1 || { cat "$TMP/log"; echo "FAIL: the program doesn't compile"; exit 1; }
# shellcheck disable=SC2086
gcc $BLZ_CSEM -DBLITZ_UNCONTAINED -O1 -w -I "$REPO/lib" "$TMP/p.c" -o "$TMP/p" -lm -lpthread || { echo "FAIL: gcc"; exit 1; }
gcc -shared -fPIC -O1 -w "$TMP/few.c" -o "$TMP/few.so" || { echo "FAIL: gcc, the preloaded calls"; exit 1; }   # cflags: not Blitz-emitted C
bad=0
ask() {   # <the answer> <VAR=value...>
    local want="$1" got; shift
    got="$(env "$@" LD_PRELOAD="$TMP/few.so" timeout 60 "$TMP/p" 2>&1)"
    [ "$got" = "$want" ] || { echo "FAIL: $*: '$got', not '$want'"; bad=1; }
}
ask "400000 bytes" SEND=0 RECV=0
ask "400000 bytes" SEND=1000 RECV=0
ask "400000 bytes" SEND=0 RECV=1000
ask "400000 bytes" SEND=1000 RECV=700
ask "400000 bytes" SEND=0 RECV=3
ask $'send: Send failed\ncut: Closed' SEND=1000 SEND_FAILS=9 RECV=0
[ "$bad" = 0 ] && echo "PASS: a message goes whole, and costs its own length"
exit "$bad"
