#!/usr/bin/env bash
# The kinds that a failure of the system has where no `test` block can make it
# happen: a stream of the program's own that fails, a signal in the middle of a
# read, a file that this user may not read, a path or host that a grant refuses,
# and every errno that has a kind.
#
#   1. each errno that means something to a caller gives its FsError and its
#      NetError, and one that means nothing gives Other: read off the runtime's
#      own functions, one row an errno. EINVAL blames the path only of a call
#      that was given one. The resolver's answers have a row each too;
#   2. stdout on /dev/full is NoSpace, and on a reader that went away BrokenPipe;
#      a file on it is NoSpace from File.write and from the close of a File;
#   3. stdin that is a folder is a failure of the read, WrongType, not the end;
#   4. a file of mode 000 is Denied, and a path or a host found at run time
#      outside the grant is OutsideGrant, and so is a link that leads out of it.
#      What is no regular file is WrongType;
#   5. a signal that OS.catchInterrupt caught breaks off a read of a program's
#      output: readAll and readLine are each an Error. They gave what had come
#      so far as if it were all of it, and half a line as if it were one;
#   6. the same of stdin, each time that it happens and not only the first;
#   7. what the leaf admits and the kernel's layer refuses is OutsideGrant too;
#   8. Command.find says NotFound only where every folder on the PATH could be
#      looked in, and a script whose interpreter no grant names is OutsideGrant.
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="${1:-$REPO/build/blitzc}"
fail() { echo "FAIL: $*"; exit 1; }
. "$REPO/tools/unchecked.sh"
if [ "$(uname -s)" != "Linux" ]; then blz_not_here "api_test_system_error_kinds.sh" "Linux, and this is $(uname -s)"; fi
[ -x "$BLITZC" ] || fail "no compiler at $BLITZC"
BLITZC="$(cd -- "$(dirname -- "$BLITZC")" && pwd)/$(basename -- "$BLITZC")"
TMP="$(mktemp -d)"
trap 'chmod -R u+rwx "$TMP"; rm -rf "$TMP"' EXIT
cd "$TMP" || fail "cannot cd to the scratch directory"
export BLITZ_HOME="$REPO"

build() {
    "$BLITZC" run "$1.blz" "$1.c" > "$1.fe" 2>&1 || { cat "$1.fe"; fail "$1: the front end rejected the program"; }
    gcc $BLZ_CSEM -I "$REPO/lib" "$1.c" -o "$1.exe" -O0 -lm -w || fail "$1: gcc rejected the program"
}
same() { [ "$2" = "$3" ] || { printf 'expected:\n%s\ngot:\n%s\n' "$2" "$3"; fail "$1"; }; }

# ── 1. errno by errno ────────────────────────────────────────────────────────
cat > table.c <<'C'
#include <preamble.h>
#define FS(e, K) if (__blitz_fs_kind(e) != __BLZ_KIND_FsError_##K) { printf("FsError of " #e ": %d\n", __blitz_fs_kind(e)); bad = 1; }
#define PATH(e, K) if (__blitz_path_kind(e) != __BLZ_KIND_FsError_##K) { printf("FsError of " #e ", of a path: %d\n", __blitz_path_kind(e)); bad = 1; }
#define DNS(r, e, K) if (__blitz_resolver_kind(r, e) != __BLZ_KIND_NetError_##K) { printf("NetError of " #r ": %d\n", __blitz_resolver_kind(r, e)); bad = 1; }
#define NET(e, K) if (__blitz_net_kind(e) != __BLZ_KIND_NetError_##K) { printf("NetError of " #e ": %d\n", __blitz_net_kind(e)); bad = 1; }
int main(void) {
    int bad = 0;
    FS(ENOENT, NotFound) FS(EEXIST, AlreadyExists) FS(EACCES, Denied) FS(EPERM, Denied) FS(EROFS, Denied)
    FS(EISDIR, WrongType) FS(ENOTDIR, WrongType) FS(ENAMETOOLONG, InvalidPath) FS(ELOOP, InvalidPath)
    FS(ENOSPC, NoSpace) FS(EDQUOT, NoSpace) FS(EFBIG, NoSpace) FS(EXDEV, CrossDevice) FS(EPIPE, BrokenPipe)
    FS(EIO, Other) FS(EMFILE, Other) FS(EBADF, Other) FS(EINVAL, Other) FS(0, Other)
    PATH(EINVAL, InvalidPath) PATH(ENAMETOOLONG, InvalidPath) PATH(ELOOP, InvalidPath) PATH(ENOENT, NotFound) PATH(EIO, Other)
    DNS(EAI_NONAME, 0, HostNotFound) DNS(EAI_NODATA, 0, HostNotFound) DNS(EAI_ADDRFAMILY, 0, HostNotFound)
    DNS(EAI_AGAIN, 0, Unreachable) DNS(EAI_FAIL, ENETUNREACH, Other) DNS(EAI_MEMORY, 0, Other)
    DNS(EAI_SYSTEM, ENETUNREACH, Unreachable) DNS(EAI_SYSTEM, EACCES, Denied) DNS(EAI_SYSTEM, EMFILE, Other)
    NET(ECONNREFUSED, Refused) NET(ENETUNREACH, Unreachable) NET(EHOSTUNREACH, Unreachable) NET(ETIMEDOUT, Unreachable)
    NET(EADDRINUSE, AddressInUse) NET(EACCES, Denied) NET(EPERM, Denied) NET(EAGAIN, WouldBlock) NET(EWOULDBLOCK, WouldBlock)
    NET(EINPROGRESS, WouldBlock) NET(ECONNRESET, Closed) NET(EPIPE, Closed) NET(ECONNABORTED, Closed)
    NET(EBADF, Other) NET(EMFILE, Other) NET(0, Other)
    return bad;
}
C
gcc $BLZ_CSEM -I "$REPO/lib" table.c -o table.exe -O0 -lm -w || fail "gcc rejected the table of errnos"
./table.exe || fail "an errno has another kind than the table above says"

# ── 2 to 4. the program's own streams, a mode and a grant ────────────────────
cat > streams.blz <<'BLZ'
import "std/net.blz"
import "std/os.blz"

allow fs path("**/open/**")
allow fs path("/dev/full")
allow fs path("/proc/self/oom_score_adj")
allow net host("127.0.0.1")
allow env, stdio

fn done(how: string, at: string) -> Result<void, StreamEnd | FsError | NetError> performs fs, net, stdio allocs
    match how
        case "flush" =>
            println("kept")
            Stdout.flush()?
        case "write" =>
            const much: string = "0123456789\n".repeat(ambient, 20000)
            Stdout.writeBytes(much.data, much.length)?
        case "line" => Stdin.readLine(ambient, 64)?
        case "eof" => Stdin.isEOF()?
        case "file" => File.write("/dev/full", "x")?
        case "close" =>
            const f: File = File.openWrite(ambient, "/dev/full")?
            const wrote: Result<void> = f.writeStr(ambient, "x")
            if wrote.ok eprintln("kept") end        // the stream has it, the device not
            f.close()?
            wrote?
        case "refused" => File.write("/proc/self/oom_score_adj", "x")?
        case "refused-more" =>
            const f: File = File.openWrite(ambient, "/proc/self/oom_score_adj")?
            const wrote: Result<void> = f.writeStr(ambient, "x".repeat(ambient, 20000))
            _ = f.close()
            wrote?
        case "link" => File.read(ambient, f"{at}/open/out")?
        case "fifo" => File.read(ambient, f"{at}/open/fifo")?
        case "mode" => File.read(ambient, f"{at}/open/locked")?
        case "read" => File.read(ambient, f"{at}/shut")?
        case "open" => File.openWrite(ambient, f"{at}/shut")?
        case "stat" => File.stat(ambient, f"{at}/shut")?
        case "dir" => Dir.open(ambient, at)?
        case _ => Net.connect("127.0.0.".concat(ambient, "2"), 9)?
    end
    return Ok()
end

fn main()
    OS.ignoreSigpipe()?
    const hows: Vec<string> = String.split(ambient, OS.getenv(ambient, "HOW"), " ")
    for i in 0 .. hows.length
        match done(hows[i], OS.getenv(ambient, "AT"))
            case Ok => eprintln("ok")
            case Error(StreamEnd.Reached) => eprintln("the end")
            case Error(FsError.Denied) => eprintln("Denied")
            case Error(FsError.OutsideGrant) => eprintln("OutsideGrant")
            case Error(FsError.WrongType) => eprintln("WrongType")
            case Error(FsError.InvalidPath) => eprintln("InvalidPath")
            case Error(FsError.NoSpace) => eprintln("NoSpace")
            case Error(FsError.BrokenPipe) => eprintln("BrokenPipe")
            case Error(NetError.OutsideGrant) => eprintln("net OutsideGrant")
            case Error(e) => eprintln(f"another kind: {e}")
        end
    end
end
BLZ
build streams
mkdir open; echo secret > open/locked; echo x > shut; chmod 000 open/locked
ln -s ../shut open/out; mkfifo open/fifo
if [ -w /dev/full ]; then
    same "a flush to a full device" NoSpace "$(HOW=flush ./streams.exe 2>&1 > /dev/full)"
    same "a write to a full device" NoSpace "$(HOW=write ./streams.exe 2>&1 > /dev/full)"
    same "a file on a full device: written whole, and closed" "$(printf 'NoSpace\nkept\nNoSpace')" "$(HOW="file close" ./streams.exe 2>&1)"
fi
if [ -w /proc/self/oom_score_adj ]; then
    # EINVAL of what was written, by a file whose path is right.
    same "a file that takes no such text" "$(printf '%s\n%s' \
        "another kind: cannot write '/proc/self/oom_score_adj': Invalid argument" "another kind: cannot write 20000 bytes to the file: Invalid argument")" \
        "$(HOW="refused refused-more" ./streams.exe 2>&1)"
fi
{ HOW=write ./streams.exe 2> gone.txt; } | true
same "a write to a reader that is gone" BrokenPipe "$(cat gone.txt)"
same "stdin that is a folder" "$(printf 'WrongType\nanother kind: cannot read stdin: the last read failed')" "$(HOW="line eof" ./streams.exe 2>&1 < "$TMP")"
same "stdin at its end" "$(printf 'the end\nok')" "$(HOW="line eof" ./streams.exe 2>&1 < /dev/null)"
if [ "$(id -u)" != 0 ]; then same "a file of mode 000" Denied "$(HOW=mode AT="$TMP" ./streams.exe 2>&1)"; fi
same "what the grant doesn't name" "$(printf 'OutsideGrant\nOutsideGrant\nOutsideGrant\nOutsideGrant\nnet OutsideGrant')" \
    "$(HOW="read open stat dir connect" AT="$TMP" ./streams.exe 2>&1)"
same "a link that leads out of the grant, and what is no file" "$(printf 'OutsideGrant\nWrongType')" \
    "$(HOW="link fifo" AT="$TMP" ./streams.exe 2>&1)"

# ── 5. a signal in the middle of a read ──────────────────────────────────────
cat > broken.blz <<'BLZ'
import "std/os.blz"
import "std/process.blz"

allow proc exec("/bin/sh")
allow env, stdio

fn next(p: Process, all: bool) -> Result<string, StreamEnd | ProcessError> performs proc allocs
    if all return p.readAll(ambient) end
    return p.readLine(ambient)
end

fn said(p: Process, all: bool) -> string performs proc allocs
    match next(p, all)
        case Ok(text) => return f"ok: {text}"
        case Error(StreamEnd.Reached) => return "the end"
        case Error(ProcessError.Other, e) => return f"Other: {e}"
        case Error(e) => return f"another kind: {e}"
    end
end

fn main()
    OS.catchInterrupt()?
    const all: bool = OS.getenv(ambient, "HOW").eq("all")
    mut c: Command = Command.new(ambient, "/bin/sh")
    c.arg("-c")
    // Half a line, then the word to be interrupted, then the rest.
    c.arg("printf on; echo ready >&2; read go; echo e; echo two")
    c.stdinPipe()
    c.stdoutPipe()
    const p: Process = c.start(ambient)?
    defer _ = p.wait()
    println(said(p, all))
    println(f"{OS.interruptedBy()}")
    p.write(ambient, "\n")?
    // The next read goes on after it, and tells the end from what broke it off.
    println(said(p, false))
    println(said(p, false))
    println(said(p, false))
end
BLZ
build broken
for how in all line; do
    : > err.txt
    HOW=$how ./broken.exe > out.txt 2> err.txt &
    pid=$!
    for _ in $(seq 100); do grep -q ready err.txt && break; sleep 0.05; done
    grep -q ready err.txt || fail "$how: the program it started said nothing"
    sleep 0.2        # it waits in the read by now
    kill -TERM "$pid"
    wait "$pid" || { cat err.txt; fail "$how: the program failed"; }
    same "a read ($how) that a signal broke off" \
        "$(printf "Other: cannot read the program's output: the read failed\n15\nok: e\nok: two\nthe end")" "$(cat out.txt)"
done

# ── 6. the same of the program's own input, twice ────────────────────────────
cat > input.blz <<'BLZ'
import "std/os.blz"

allow env, proc, stdio

fn main()
    OS.catchInterrupt()?
    for i in 0 .. 5
        match Stdin.readLine(ambient, 64)
            case Ok(text) => println(f"ok: {text}")
            case Error(StreamEnd.Reached) => println("the end")
            case Error(e) => println(f"{OS.interruptedBy()} {e}")
        end
        Stdout.flush()?
    end
end
BLZ
build input
mkfifo in
: > out.txt
./input.exe < in > out.txt 2>&1 &
pid=$!
exec 7> in
lines() { for _ in $(seq 100); do [ "$(wc -l < out.txt)" -ge "$1" ] && return; sleep 0.05; done; cat out.txt; fail "stdin: no answer number $1"; }
printf 'on' >&7;      sleep 0.3; kill -TERM "$pid"; lines 1
printf 'e\ntw' >&7;   lines 2; sleep 0.3; kill -TERM "$pid"; lines 3
printf 'o' >&7;       exec 7>&-
wait "$pid" || { cat out.txt; fail "stdin: the program failed"; }
same "two reads of stdin that a signal broke off" \
    "$(printf '15 cannot read stdin: the read failed\nok: e\n15 cannot read stdin: the read failed\nok: o\nthe end')" "$(cat out.txt)"

# ── 7. what the leaf admits and the kernel refuses ───────────────────────────
# The kernel's rule is on what the grant's path named when the program started,
# here a file, which carries no right to make or move an entry. A folder that
# takes its place later is under the same path, so the leaf's check admits it.
cat > late.blz <<BLZ
import "std/os.blz"

allow fs path("$TMP/late/**")
allow env, stdio

fn change(how: string, at: string) -> Result<void, FsError> performs fs allocs
    match how
        case "rename" => return File.rename(f"{at}/a", f"{at}/b")
        case "link" => return File.link(f"{at}/a", f"{at}/c")
        case "folder" => return Dir.create(f"{at}/d")
        case _ => return File.write(f"{at}/e", "x")
    end
end

fn main()
    const at: string = OS.getenv(ambient, "AT")
    eprintln("ready")
    _ = Stdin.readLine(ambient, 8)
    const hows: Vec<string> = "rename link folder write".split(ambient, " ")
    for i in 0 .. hows.length
        match change(hows[i], at)
            case Ok => println("ok")
            case Error(FsError.OutsideGrant) => println("OutsideGrant")
            case Error(e) => println(f"another kind: {e}")
        end
    end
end
BLZ
build late
echo x > late; rm -f in; mkfifo in; : > err.txt
AT="$TMP/late" BLITZ_CONTAIN_REPORT="$TMP/late.rep" ./late.exe < in > out.txt 2> err.txt &
pid=$!
exec 7> in
for _ in $(seq 100); do grep -q ready err.txt && break; sleep 0.05; done
grep -q ready err.txt || fail "late: the program did not start: $(cat err.txt)"
rm late; mkdir late; echo x > late/a
echo go >&7; exec 7>&-
wait "$pid" || { cat err.txt; fail "late: the program failed"; }
if grep -q '"kernel":"landlock' late.rep; then
    same "a change that only the kernel refused" "$(printf 'OutsideGrant\nOutsideGrant\nOutsideGrant\nOutsideGrant')" "$(cat out.txt)"
    LANDLOCK=1
else
    LANDLOCK=0; echo "note: this kernel has no Landlock: what only it refuses is not tried"
fi

# ── 8. a program that is looked up, and one that needs another ───────────────
cat > look.blz <<BLZ
import "std/os.blz"
import "std/process.blz"

allow fs path("$TMP/open/**")
allow proc exec("$TMP/script")
allow env, stdio

fn found(name: string) -> string performs env, fs allocs
    match Command.find(ambient, name)
        case Ok(path) => return path
        case Error(ProcessError.NotFound) => return "NotFound"
        case Error(ProcessError.OutsideGrant) => return "OutsideGrant"
        case Error(ProcessError.Denied) => return "Denied"
        case Error(e) => return f"another kind: {e}"
    end
end

fn main()
    println(found("tool"))
    println(found("no-such-tool"))
    if OS.getenv(ambient, "HOW").eq("script")
        mut c: Command = Command.new(ambient, "$TMP/script")
        match c.run(ambient)
            case Ok => println("ok")
            case Error(ProcessError.OutsideGrant) => println("OutsideGrant")
            case Error(e) => println(f"another kind: {e}")
        end
    end
end
BLZ
build look
mkdir open/bin open/empty open/locked.d shut.d
printf '#!/bin/sh\n:\n' | tee script > open/bin/tool; chmod +x script open/bin/tool; chmod 000 open/locked.d
at() { PATH="$1" ./look.exe 2>&1; }
same "a PATH that could all be looked in" "$(printf '%s\nNotFound' "$TMP/open/bin/tool")" "$(at "$TMP/open/empty:$TMP/open/none:$TMP/open/bin")"
same "a folder of the PATH that no grant names" "$(printf '%s\nOutsideGrant' "$TMP/open/bin/tool")" "$(at "$TMP/shut.d:$TMP/open/bin")"
if [ "$(id -u)" != 0 ]; then
    same "a folder of the PATH that this user may not search" "$(printf '%s\nDenied' "$TMP/open/bin/tool")" "$(at "$TMP/open/locked.d:$TMP/open/bin")"
fi
if [ "$LANDLOCK" = 1 ]; then
    same "a script whose interpreter no grant names" OutsideGrant "$(HOW=script at "$TMP/open/bin" | tail -1)"
fi

echo "ok: the failures of the system have the kind their caller asks for"
