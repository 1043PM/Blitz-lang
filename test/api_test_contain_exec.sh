#!/usr/bin/env bash
# The programs a program starts (R73 D5; src/grant.blz, lib/preamble.h
# "Containment" and "The leaf check of a program"). `allow proc exec("<abs>")`
# names each program; one block per rule, each with the input of the next shape
# beside it:
#   1. the grant prints the programs and the layers that hold them — the
#      program `landlock+seccomp`, what it starts `landlock+seccomp-denylist` —
#      and the JSON lists them;
#   2. E_GRANT_REQUIRED: a program that starts one no `exec(...)` covers is
#      refused at compile time, naming the call path;
#   3. the leaf: a computed program that no grant names is an Error
#      naming the grant, in the contained build and the uncontained one alike;
#   4. the kernel: Landlock admits executing only the granted programs — a
#      program the leaf cannot see, started by a program that was granted, a
#      file the test makes and checks is not the granted one, is refused by the
#      kernel, the shell's 126; a shell is such a program too, admitted only
#      where a grant names it; the same C built -DBLITZ_UNCONTAINED runs both
#      (non-vacuity);
#   5. what a started program may touch: beneath the `path(...)` grants of the
#      file that starts it, and nothing else;
#   6. the system-call layer it inherits: no `net`, no socket — for the child;
#   7. a real toolchain (open point a): gcc, as, ld and gcc's own versioned
#      programs under one subtree pattern compile and link a C file; without the
#      subtree, gcc cannot execute cc1;
#   8. the program keeps its allowlist (R73 §3.7): its programs are
#      started by a spawner forked before it, so the program itself cannot fork
#      or execute (an injected fork, which the uncontained build makes), it
#      starts programs from several threads at once, each with its own status,
#      and a pipe it opens to write is the started program's standard input;
#   9. a grant admits a FILE, under every name it has: the kernel's rule is on
#      the inode the name resolves to, so another hardlink of a granted file
#      runs and a distinct copy does not, and the containment report states,
#      per `exec(...)` grant, the file a symlink resolves to and the count of
#      the other names — the facts only the machine that runs it has.
#  10. a time limit is held outside the program: one killed (SIGKILL) while the
#      program it started runs leaves nothing behind once the limit is over, in
#      the contained build and the uncontained one alike.
#  11. each interrupt is answered for once (11b), and
#      a signal sent to the group that the program catches (OS.catchInterrupt)
#      ends what it had started, and it can start others afterwards;
#  12. a program begun with standard streams closed starts others, and what it
#      prints goes into no file or socket of its own, and is an error still;
#  13. the limit of a program that heads a group ends what is left of the group,
#      that program itself ended or not, and nothing stays where nothing is left;
#  14. Command.find gives what this user may execute, and names the grant that
#      kept it from looking;
#  15. a program's name has to match a grant, and so has the file it leads to: a
#      link that a pattern admits starts what it names inside, and leads to
#      nothing outside; one that a grant names whole is the file it leads to;
#  16. a script that its interpreter kept from starting names the interpreter.
# Rows 11 to 16 hold in the contained build and the uncontained one alike.
# Every row compiles against the tree's std/, whose Command.new and Process_rawStart
# carry `@exec(program)`; the programs live beside a copy of it, because the
# compiler reads the prelude from the working directory.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
case "$BLITZC" in /*) ;; *) BLITZC="$REPO/$BLITZC" ;; esac
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
. "$REPO/tools/unchecked.sh"
[ "$(uname -s)" = Linux ] || { blz_not_here "api_test_contain_exec.sh" "Linux, and this is $(uname -s)"; }

# The std/ the programs compile against: the tree's.
H="$TMP/home"
mkdir -p "$H"
cp -r "$REPO/std" "$REPO/lib" "$H/"
[ "$(grep -c '^@exec(program)' "$H/std/process.blz")" = 2 ] || fail "std/process.blz does not mark Command.new and Process_rawStart @exec(program)"

# What the programs below say of the program they start: how it ended (its
# status, or - and the signal) and what it printed, or why it could not start.
# `run` gives it the words of a line; `shell` is a line of shell, whose program
# is /bin/sh like any other, so its caller's grant names it.
RUNS=$(cat <<'EOF'

fn said(arena: *Arena, c: *Command) -> string performs proc
    c.stderrNull()
    match c.run(arena)
        case Error(e) => return f"error: {e}"
        case Ok(out) =>
            const text: string = out.stdout.trim(arena)
            match out.exit
                case ProcessExit.Exited(status) => return f"{status} {text}"
                case ProcessExit.Signalled(signal) => return f"-{signal} {text}"
                case ProcessExit.TimedOut => return f"timed out {text}"
            end
    end
end

@exec(program)
fn run(arena: *Arena, program: string, line: string) -> string performs proc
    mut c: Command = Command.new(arena, program)
    const words: Vec<string> = line.split(arena, " ")
    for i in 0 .. words.length
        c.arg(words[i])
    end
    return said(arena, &c)
end
EOF
)
SHELL_LINE=$(cat <<'EOF'

fn shell(arena: *Arena, text: string) -> string performs proc
    mut c: Command = Command.new(arena, "/bin/sh")
    c.arg("-c")
    c.arg(text)
    return said(arena, &c)
end
EOF
)

# build <name> [gcc flags…]: $H/<name>.blz → $H/<name>
build() {
    local n="$1"; shift
    (cd "$H" && BLITZ_HOME="$H" "$BLITZC" "$n.blz" "$n.c") > "$H/$n.fe" 2>&1 || { cat "$H/$n.fe"; fail "$n: the front end rejected it"; }
    gcc "$@" $BLZ_CSEM -I "$REPO/lib" "$H/$n.c" -o "$H/$n" -O0 -lm -w || fail "$n: gcc rejected it"
}
report() { grep -o -m1 "\"$2\":[^,}]*" "$1" | cut -d: -f2 | tr -d '"'; }
# held <path>: the report entry Landlock's rule on exec("<path>") states on this
# machine — the file a symlink resolves to, and the other names of that file.
held() {
    local f n e
    f=$(readlink -f -- "$1"); n=$(stat -L -c %h -- "$1")
    e="{\"exec\":\"$1\""
    [ "$f" != "$1" ] && e="$e,\"file\":\"$f\""
    [ "$n" -gt 1 ] && e="$e,\"other_names\":$((n - 1))"
    echo "$e}"
}
RUN="$TMP/run"
mkdir -p "$RUN/data" "$RUN/bin"
echo hello > "$RUN/data/x.txt"
echo SECRET > "$RUN/secret.txt"
# The program no grant names: a file of its own, not /usr/bin/cat under another
# name — a grant admits the file its name resolves to, under every name that
# file has (row 9), so a program sharing the granted inode would be admitted.
# A copy of id keeps its name: a multicall binary (uutils) runs as its name.
cp /usr/bin/id "$RUN/bin/id"
[ "$(stat -L -c %d:%i /usr/bin/cat)" != "$(stat -L -c %d:%i "$RUN/bin/id")" ] \
    || fail "the program no grant names is the granted file /usr/bin/cat under another name"

{
    cat <<'EOF'
import "std/process.blz"
allow proc exec("/usr/bin/cat")
allow proc exec("/bin/sh")
allow fs path("data/**")
EOF
    echo "$RUNS"; echo "$SHELL_LINE"
    cat <<'EOF'

fn main()
    println(run(ambient, "/usr/bin/cat", "data/x.txt"))
    println(run(ambient, "/usr/bin/cat", "secret.txt"))
    println(shell(ambient, "bin/id -u"))
    println(run(ambient, "/usr/bin/".concat(ambient, "id"), "-u"))
end
EOF
} > "$H/p.blz"

# ── 1. the grant ──
G=$(cd "$H" && BLITZ_HOME="$H" "$BLITZC" graph query p.blz grant main) || fail "graph query grant: $G"
[ "$(jq -r '.grant.processes' <<< "$G")" = listed ] || fail "processes scope: $(jq -c .grant <<< "$G")"
[ "$(jq -r '.grant.programs.bounds[0].pattern' <<< "$G")" = /usr/bin/cat ] || fail "programs bound: $(jq -c .grant.programs <<< "$G")"
[ "$(jq -r '.grant.kernel' <<< "$G")" = landlock+seccomp ] || fail "kernel: $(jq -r .grant.kernel <<< "$G")"
LINE=$(jq -r '.grant.printed[] | select(startswith("processes:"))' <<< "$G")
case "$LINE" in
    'processes: the program /usr/bin/cat — the file that path names when the program starts, under every name that file has, from exec("/usr/bin/cat"); the program /bin/sh — the file that path names when the program starts, under every name that file has, from exec("/bin/sh") — each run with the loader it names, read access to the system libraries (/lib, /lib64, /usr/lib, /usr/lib64) and the null device, the loader, like a program, as a file under every name it has'*'; they may also read and write subtree ./data (rooted at the launch directory), from path("data/**")') ;;
    *) fail "processes line: $LINE" ;;
esac

# ── 2. E_GRANT_REQUIRED ──
cat > "$H/req.blz" <<'EOF'
import "std/process.blz"

fn main()
    mut c: Command = Command.new(ambient, "/usr/bin/true")
    _ = c.run(ambient)
end
EOF
OUT=$(cd "$H" && BLITZ_HOME="$H" "$BLITZC" req.blz req.c 2>&1) && fail "a program that starts one no exec(...) covers compiled"
grep -q 'E_GRANT_REQUIRED: main starts a program through Process_rawStart, and no `exec(...)` grant covers the call: main → Command_run → Command_launch → Process_rawStart' <<< "$OUT" \
    || fail "E_GRANT_REQUIRED text: $OUT"
grep -qF 'Add `allow proc exec("/usr/bin/true")` to req.blz' <<< "$OUT" || fail "E_GRANT_REQUIRED does not name the program main starts: $OUT"
# A Command made in another file is started here, and this file's grants judge it.
mkdir -p "$H/lib_other"
cat > "$H/lib_other/made.blz" <<'EOF'
import "std/process.blz"
allow proc exec("/usr/bin/id")

pub fn made(arena: *Arena) -> Command
    return Command.new(arena, "/usr/bin/id")
end
EOF
cat > "$H/other.blz" <<'EOF'
import "std/process.blz"
import "lib_other/made.blz"
allow proc exec("/usr/bin/cat")

fn main()
    mut c: Command = made(ambient)
    println(c.run(ambient).error)
end
EOF
build other
[ "$("$H/other")" = "cannot start '/usr/bin/id': outside this program's grant (allow proc exec(\"/usr/bin/cat\") in other.blz)" ] \
    || fail "a Command made under another file's grant: $("$H/other")"

# ── 3–5. the leaf, the kernel, what the child may touch ──
build p
gcc -DBLITZ_UNCONTAINED $BLZ_CSEM -I "$REPO/lib" "$H/p.c" -o "$H/p_open" -O0 -lm -w || fail "uncontained build"
(cd "$RUN" && BLITZ_CONTAIN_REPORT="$TMP/p.rep" "$H/p") > "$TMP/p.out" 2> "$TMP/p.err" || fail "p did not run: $(cat "$TMP/p.out")"
(cd "$RUN" && "$H/p_open") > "$TMP/p_open.out" 2> "$TMP/p_open.err" || fail "p_open did not run: $(cat "$TMP/p_open.out")"
ABI=$(report "$TMP/p.rep" landlock_abi)
LAYER=$(report "$TMP/p.rep" kernel)
CHILDREN=$(report "$TMP/p.rep" children)
DENIAL="error: cannot start '/usr/bin/id': outside this program's grant (allow proc exec(\"/usr/bin/cat\"), exec(\"/bin/sh\") in p.blz)"
[ "$(sed -n 4p "$TMP/p_open.out")" = "$DENIAL" ] || fail "uncontained leaf: $(sed -n 4p "$TMP/p_open.out")"
[ "$(sed -n 4p "$TMP/p.out")" = "$DENIAL" ] || fail "contained leaf: $(sed -n 4p "$TMP/p.out")"
# non-vacuity: without the kernel layer, the program the shell starts runs and the secret is read
[ "$(sed -n 2p "$TMP/p_open.out")" = "0 SECRET" ] || fail "uncontained cat secret: $(sed -n 2p "$TMP/p_open.out")"
[ "$(sed -n 3p "$TMP/p_open.out")" = "0 $(id -u)" ] || fail "uncontained id: $(sed -n 3p "$TMP/p_open.out")"
if [ "${ABI:-0}" -gt 0 ]; then
    [ "$LAYER" = landlock+seccomp ] || fail "a program that starts what exec(...) names installed '$LAYER'"
    [ "$CHILDREN" = landlock+seccomp-denylist ] || fail "the programs it starts run under '$CHILDREN'"
    [ "$(sed -n 1p "$TMP/p.out")" = "0 hello" ] || fail "cat beneath the file's path grant: $(sed -n 1p "$TMP/p.out")"
    [ "$(sed -n 2p "$TMP/p.out")" = "1 " ] || fail "cat outside the file's path grant: $(sed -n 2p "$TMP/p.out")"
    [ "$(sed -n 3p "$TMP/p.out")" = "126 " ] || fail "the kernel let the shell execute a program no grant names: $(sed -n 3p "$TMP/p.out")"
    [ "$(jq -c '.programs' "$TMP/p.rep")" = "[$(held /usr/bin/cat),$(held /bin/sh)]" ] || fail "the report of its grants: $(jq -c .programs "$TMP/p.rep"), on this machine $(held /usr/bin/cat),$(held /bin/sh)"
else
    blz_part_not_here "rows 4, 5 and 7 of api_test_contain_exec.sh" "a kernel with Landlock"
    [ "$LAYER" = seccomp ] || fail "without Landlock the layer is '$LAYER'"
    [ "$CHILDREN" = seccomp-denylist ] || fail "without Landlock the programs it starts run under '$CHILDREN'"
fi

# ── 6. the system-call layer the child inherits: no `net`, no socket ──
cat > "$TMP/sock.c" <<'EOF'
#include <stdio.h>
#include <string.h>
#include <errno.h>
#include <sys/socket.h>
int main(void) { int s = socket(AF_INET, SOCK_DGRAM, 0); printf("%s\n", s >= 0 ? "socket" : strerror(errno)); return 0; }
EOF
gcc -o "$RUN/bin/sock" "$TMP/sock.c" || fail "sock.c"
{
    echo 'import "std/process.blz"'
    echo "allow proc exec(\"$RUN/bin/sock\")"
    echo "$RUNS"
    echo 'fn main()'
    echo "    println(run(ambient, \"$RUN/bin/sock\", \"-\"))"
    echo 'end'
} > "$H/s.blz"
build s
gcc -DBLITZ_UNCONTAINED $BLZ_CSEM -I "$REPO/lib" "$H/s.c" -o "$H/s_open" -O0 -lm -w || fail "uncontained s"
[ "$(cd "$RUN" && "$H/s_open")" = "0 socket" ] || fail "uncontained child could not open a socket"
[ "$(cd "$RUN" && "$H/s")" = "0 Function not implemented" ] || fail "a child of a program without net opened a socket: $(cd "$RUN" && "$H/s")"

# A program that was granted starts a shell: that shell needs a grant of its own.
for t in noshell withshell; do
    {
        echo 'import "std/process.blz"'
        echo 'allow proc exec("/usr/bin/env")'
        [ $t = withshell ] && echo 'allow proc exec("/bin/sh")'
        echo "$RUNS"
        echo 'fn main()'
        echo '    println(run(ambient, "/usr/bin/env", "/bin/sh -c pwd"))'
        echo 'end'
    } > "$H/$t.blz"
    build $t
done
[ "$(cd "$RUN" && "$H/withshell")" = "0 $RUN" ] || fail "env starts the granted shell: $(cd "$RUN" && "$H/withshell")"
if [ "${ABI:-0}" -gt 0 ]; then
    [ "$(cd "$RUN" && "$H/noshell")" = "126 " ] || fail "a shell that no grant names was started: $(cd "$RUN" && "$H/noshell")"
fi

# ── 7. a real toolchain ──
if [ "${ABI:-0}" -gt 0 ] && command -v gcc > /dev/null; then
    GCC=$(command -v gcc); AS=$(command -v as); LD=$(command -v ld)
    CC1=$(gcc -print-prog-name=cc1)
    GCCLIB=$(dirname "$(dirname "$CC1")")            # …/gcc/<target>: every version's programs
    for t in tc tc_short; do
        {
            echo 'import "std/process.blz"'
            echo "allow proc exec(\"$GCC\")"
            echo "allow proc exec(\"$AS\")"
            echo "allow proc exec(\"$LD\")"
            echo 'allow proc exec("/bin/sh")'
            [ $t = tc ] && echo "allow proc exec(\"$GCCLIB/**\")"
            echo 'allow fs path("build/**")'
            echo 'allow fs path("/usr/include/**")'
            cat <<'EOF'

fn main()
    mut c: Command = Command.new(ambient, "/bin/sh")
    c.env("TMPDIR", "build")
    c.arg("-c")
    c.arg("@GCC@ -o build/x build/x.c 2>&1; echo status=$?; ./build/x; echo run=$?")
    match c.run(ambient)
        case Ok(out) => print(out.stdout)
        case Error(e) => println(e)
    end
end
EOF
        } | sed "s|@GCC@|$GCC|" > "$H/$t.blz"     # started by the path its grant names
        build $t
        mkdir -p "$RUN/build"; rm -f "$RUN/build/x"
        echo 'int main(void) { return 7; }' > "$RUN/build/x.c"
        (cd "$RUN" && "$H/$t") > "$TMP/$t.out" 2>&1
    done
    grep -q '^status=0$' "$TMP/tc.out" || fail "gcc under its grant: $(cat "$TMP/tc.out")"
    grep -q '^run=126$' "$TMP/tc.out" || fail "the binary gcc made was executed, though no grant names it: $(cat "$TMP/tc.out")"
    grep -q 'cannot execute.*cc1' "$TMP/tc_short.out" || fail "gcc without its programs' subtree: $(cat "$TMP/tc_short.out")"
fi
# ── 8. the program keeps its allowlist; the spawner starts its programs ──
# The injected fork runs right after the grant is installed, through no leaf:
# the allowlist refuses it (ENOSYS); built uncontained it forks.
{
    cat <<'EOF'
import "std/process.blz"
import "std/concurrency.blz"
allow proc exec("/usr/bin/cat")
allow proc exec("/bin/sh")
allow fs path("pipe/*")
allow sync
EOF
    echo "$RUNS"; echo "$SHELL_LINE"
    cat <<'EOF'

fn worker(ch: Channel<i64>, n: i64) -> Result<void> performs proc, sync
    mut arena = Arena.new(4096)
    defer arena.destroy()
    mut good: i64 = 0
    if shell(&arena, f"echo {n}; exit {n}").eq(f"{n} {n}") good = 1 end
    ch.send(good)?
    return Ok()
end

fn main() performs proc, sync, fs
    mut arena = Arena.new(4096)
    defer arena.destroy()
    mut ch: Channel<i64> = Channel.new(&arena, 8)
    for i in 1 .. 7
        spawn(&arena) worker(ch, i)
    end
    mut good: i64 = 0
    for i in 1 .. 7
        good = good + (ch.recv(&arena) ?? 0)
    end
    println(f"threads: {good}")
    const f: File = File.openWrite(&arena, "pipe/piped.txt")?
    mut c: Command = Command.new(&arena, "/usr/bin/cat")
    c.stdinPipe()
    c.stdoutTo(f)
    const p: Process = c.start(&arena)?
    p.write(&arena, "piped")?
    println(f"write: {(p.wait()?).succeeded()}")
    f.close()?
end
EOF
} > "$H/k.blz"
if (cd "$H" && BLITZ_HOME="$H" "$BLITZC" k.blz k.c) > "$H/k.fe" 2>&1; then
    INJ='{ errno = 0; pid_t fp = fork(); if (fp == 0) _exit(0); if (fp > 0) { waitpid(fp, NULL, 0); printf("fork: made\n"); } else printf("fork: %s\n", strerror(errno)); }'
    grep -q '__blitz_contain_install(&__blitz_contain_main);' "$H/k.c" || fail "k: main installs no grant"
    CODE="$INJ" awk '{ print } /__blitz_contain_install\(&__blitz_contain_main\);/ { print ENVIRON["CODE"] }' "$H/k.c" > "$H/k.inj.c"
    gcc $BLZ_CSEM -I "$REPO/lib" "$H/k.inj.c" -o "$H/k" -O0 -lm -lpthread -w || fail "k: gcc rejected it"
    gcc -DBLITZ_UNCONTAINED $BLZ_CSEM -I "$REPO/lib" "$H/k.inj.c" -o "$H/k_open" -O0 -lm -lpthread -w || fail "k: uncontained build"
    rm -rf "$RUN/pipe"
    echo WRONG > "$TMP/stdin.txt"
    (cd "$RUN" && BLITZ_CONTAIN_REPORT="$TMP/k.rep" "$H/k" < "$TMP/stdin.txt") > "$TMP/k.out" 2>&1 || fail "k did not run: $(cat "$TMP/k.out")"
    (cd "$RUN" && "$H/k_open") > "$TMP/k_open.out" 2>&1 || fail "k_open did not run: $(cat "$TMP/k_open.out")"
    grep -qxF 'fork: made' "$TMP/k_open.out" || fail "uncontained, the injected fork failed: $(cat "$TMP/k_open.out")"
    grep -qxF 'fork: Function not implemented' "$TMP/k.out" || fail "a program that starts others forked outside its spawner: $(cat "$TMP/k.out")"
    grep -qxF 'threads: 6' "$TMP/k.out" || fail "programs started from six threads at once: $(cat "$TMP/k.out")"
    grep -qxF 'write: true' "$TMP/k.out" || fail "a pipe the program writes to: $(cat "$TMP/k.out")"
    # The standard input of what it starts is the pipe the program holds, never
    # the program's own (which reads WRONG): the wait closes it, the end of it.
    [ "$(cat "$RUN/pipe/piped.txt")" = piped ] || fail "a program started to be written to read: $(cat "$RUN/pipe/piped.txt" 2>&1)"
    [ "$(report "$TMP/k.rep" syscalls)" -gt 10 ] || fail "the program's own filter is not the allowlist: $(cat "$TMP/k.rep")"
    [ "$(report "$TMP/k.rep" kernel)" = "$LAYER" ] || fail "k installed '$(report "$TMP/k.rep" kernel)', not '$LAYER'"
else
    cat "$H/k.fe"; fail "k: the front end rejected it"
fi

# ── 9. a grant admits a file, under every name it has ──
if [ "${ABI:-0}" -gt 0 ]; then
    # Each name ends in `id`: a multicall binary (uutils) runs as its name.
    HL="$TMP/hl"
    mkdir -p "$HL/one" "$HL/two" "$HL/link" "$HL/other"
    cp /usr/bin/id "$HL/one/id"
    ln "$HL/one/id" "$HL/two/id"          # the same file, a second name
    ln -s ../one/id "$HL/link/id"         # a name that resolves to it
    cp /usr/bin/id "$HL/other/id"         # a file of its own
    [ "$(stat -c %d:%i "$HL/one/id")" = "$(stat -c %d:%i "$HL/two/id")" ] || fail "two/id is not one/id under another name"
    [ "$(stat -c %d:%i "$HL/one/id")" != "$(stat -c %d:%i "$HL/other/id")" ] || fail "other/id is one/id under another name"
    {
        echo 'import "std/process.blz"'
        echo "allow proc exec(\"$HL/one/id\")"
        echo "allow proc exec(\"$HL/link/id\")"
        echo 'allow proc exec("/bin/sh")'
        echo "$RUNS"; echo "$SHELL_LINE"
        echo 'fn main()'
        echo "    println(run(ambient, \"$HL/one/id\", \"-u\"))"
        echo "    println(shell(ambient, \"$HL/two/id -u\"))"
        echo "    println(shell(ambient, \"$HL/other/id -u\"))"
        echo 'end'
    } > "$H/hl.blz"
    build hl
    G=$(cd "$H" && BLITZ_HOME="$H" "$BLITZC" graph query hl.blz grant main) || fail "graph query grant hl: $G"
    BOUND="the program $HL/one/id — the file that path names when the program starts, under every name that file has"
    [ "$(jq -r '.grant.programs.bounds[0].boundary' <<< "$G")" = "$BOUND" ] || fail "the boundary of exec(\"$HL/one/id\"): $(jq -r '.grant.programs.bounds[0].boundary' <<< "$G")"
    (cd "$RUN" && BLITZ_CONTAIN_REPORT="$TMP/hl.rep" "$H/hl") > "$TMP/hl.out" 2>&1 || fail "hl did not run: $(cat "$TMP/hl.out")"
    [ "$(sed -n 1p "$TMP/hl.out")" = "0 $(id -u)" ] || fail "the granted name: $(sed -n 1p "$TMP/hl.out")"
    [ "$(sed -n 2p "$TMP/hl.out")" = "0 $(id -u)" ] || fail "another name of the granted file, which the grant states it admits: $(sed -n 2p "$TMP/hl.out")"
    [ "$(sed -n 3p "$TMP/hl.out")" = "126 " ] || fail "the kernel let the shell execute a distinct file: $(sed -n 3p "$TMP/hl.out")"
    # What the report states: the count of one's other names, and the file link resolves to.
    [ "$(jq -c '.programs[0]' "$TMP/hl.rep")" = "{\"exec\":\"$HL/one/id\",\"other_names\":1}" ] || fail "the report of exec(\"$HL/one/id\"): $(jq -c '.programs[0]' "$TMP/hl.rep")"
    [ "$(jq -c '.programs[1]' "$TMP/hl.rep")" = "{\"exec\":\"$HL/link/id\",\"file\":\"$HL/one/id\",\"other_names\":1}" ] || fail "the report of exec(\"$HL/link/id\"): $(jq -c '.programs[1]' "$TMP/hl.rep")"
    [ "$(jq -c '.programs[0]' "$TMP/hl.rep")" = "$(held "$HL/one/id")" ] && [ "$(jq -c '.programs[1]' "$TMP/hl.rep")" = "$(held "$HL/link/id")" ] \
        || fail "the report disagrees with this machine's files: $(jq -c .programs "$TMP/hl.rep")"
fi

# ── 10. a limit outlives the program that set it ──
cat > "$H/lim.blz" <<'EOF'
import "std/process.blz"

allow proc exec("/bin/sh")
allow proc exec("/usr/bin/sleep")
allow fs path("lim.pids")

fn main()
    mut c: Command = Command.new(ambient, "/bin/sh")
    c.arg("-c")
    c.arg("/usr/bin/sleep 60 & echo $$ $! > lim.pids; wait")
    c.ownGroup()
    c.timeout(3000)
    const started: Result<Process> = c.start(ambient)
    if started.ok
        const p: Process = started.value
        const exit: Result<ProcessExit> = p.wait()
        println(exit.ok)
    else
        println(started.error)
    end
end
EOF
build lim
gcc -DBLITZ_UNCONTAINED $BLZ_CSEM -I "$REPO/lib" "$H/lim.c" -o "$H/lim_open" -O0 -lm -w || fail "lim: uncontained build"
for b in lim lim_open; do
    rm -f "$RUN/lim.pids"
    (cd "$RUN" && exec "$H/$b") > "$TMP/$b.out" 2>&1 &
    owner=$!
    for _ in $(seq 100); do [ -s "$RUN/lim.pids" ] && break; sleep 0.02; done
    read -r one two < "$RUN/lim.pids" || fail "$b: the program it starts did not run: $(cat "$TMP/$b.out")"
    kill -KILL "$owner"; wait "$owner" 2>/dev/null
    kill -0 "$one" 2>/dev/null && kill -0 "$two" 2>/dev/null || fail "$b: what it started ended with it, before the limit"
    for _ in $(seq 300); do kill -0 "$one" 2>/dev/null || kill -0 "$two" 2>/dev/null || break; sleep 0.05; done
    if kill -0 "$one" 2>/dev/null || kill -0 "$two" 2>/dev/null; then
        kill -KILL "$one" "$two" 2>/dev/null; fail "$b: what it started runs on after its limit"
    fi
done

# both <name> [gcc flags…]: $H/<name>.blz → $H/<name>, and $H/<name>_open without the kernel half
both() {
    local n="$1"; shift
    build "$n" "$@"
    gcc -DBLITZ_UNCONTAINED "$@" $BLZ_CSEM -I "$REPO/lib" "$H/$n.c" -o "$H/${n}_open" -O0 -lm -w || fail "$n: uncontained build"
}

# ── 11. a caught signal of the group ends what was started, not the starting ──
{
    printf '%s\n' 'import "std/process.blz"' 'import "std/os.blz"' 'allow proc exec("/bin/sh")' 'allow env'
    echo "$RUNS"; echo "$SHELL_LINE"
    cat <<'EOF'

fn main()
    OS.catchInterrupt()?
    const sig: string = OS.getArg(ambient, 1)
    println(shell(ambient, f"kill -{sig} 0; echo on"))
    println(OS.interruptedBy())
    println(shell(ambient, "echo cleanup"))
end
EOF
} > "$H/int.blz"
both int
# A job that a shell runs beside itself is begun ignoring SIGINT: `began` gives
# each signal its default, in a session of its own.
began() { python3 -c 'import os, signal, sys
for s in (signal.SIGINT, signal.SIGHUP, signal.SIGTERM): signal.signal(s, signal.SIG_DFL)
os.execvp("setsid", ["setsid", "-w"] + sys.argv[1:])' "$@"; }
for b in int int_open; do
    for s in INT:2 HUP:1 TERM:15; do
        OUT=$(cd "$RUN" && began "$H/$b" "${s%:*}" 2>&1)
        [ "$OUT" = "-${s#*:} "$'\n'"${s#*:}"$'\n'"0 cleanup" ] || fail "$b: SIG${s%:*} to the group, caught: $OUT"
    done
    # One the program was started ignoring is ignored by what it starts too.
    OUT=$(cd "$RUN" && began sh -c 'trap "" HUP; exec "$0" HUP' "$H/$b" 2>&1)
    [ "$OUT" = "0 on"$'\n'"0"$'\n'"0 cleanup" ] || fail "$b: a SIGHUP it was started ignoring: $OUT"
done
# Asking needs no right over processes: a program that may only read its
# environment asks, is told 0, and is ended by the signal it never caught.
cat > "$H/ask.blz" <<'EOF'
import "std/os.blz"

allow env, stdio

fn main()
    println(OS.interruptedBy())
    Stdout.flush()?
    loop
        if OS.interruptedBy() != 0 break end
    end
end
EOF
both ask
for b in ask ask_open; do
    OUT=$(timeout --preserve-status -s TERM 1 "$H/$b" 2>&1); ST=$?
    [ "$OUT" = 0 ] && [ "$ST" = 143 ] || fail "$b: asks with env alone: status $ST, $OUT"
done

# ── 11b. an interrupt is answered for once, and the next is the first again ──
# A server that handles its Ctrl-C and goes on, and a program that waits for it.
{
    printf '%s\n' 'import "std/process.blz"' 'import "std/os.blz"' 'allow proc exec("/bin/sh")' 'allow proc exec("/usr/bin/sleep")' 'allow env'
    cat <<'EOF'

fn main()
    OS.catchInterrupt()?
    mut c: Command = Command.new(ambient, "/bin/sh")
    c.arg("-c")
    c.arg("n=0; trap 'n=$((n + 1)); echo handled $n' INT; echo up; while [ $n -lt 3 ]; do sleep 0.05; done; echo bye; exit 7")
    const server: Process = c.start(ambient)?
    mut seen: i64 = 0
    loop
        if server.ended(-1)? break end
        if OS.interruptedBy() == 2 seen = seen + 1 end
    end
    // The third ends the server too, which may be seen first.
    if OS.interruptedBy() == 2 seen = seen + 1 end
    match server.wait()?
        case ProcessExit.Exited(status) => println(f"it ended with {status}, after {seen}; {OS.interruptedBy()}")
        case ProcessExit.Signalled(signal) => println(f"signal {signal}")
        case ProcessExit.TimedOut => println("timed out")
    end
end
EOF
} > "$H/srv.blz"
both srv
# One that never asks is ended by the second, by that signal.
cat > "$H/deaf.blz" <<'EOF'
import "std/os.blz"

fn main()
    OS.catchInterrupt()?
    println("up")
    Stdout.flush()?
    sleep(20)
    sleep(20)
    println("still here")
end
EOF
both deaf
# ctrl_c <program>: it alone in a group, which gets a SIGINT for each line it prints
# (three at most), as a terminal sends one; what it printed, and how it ended.
ctrl_c() { timeout 60 python3 -c 'import os, signal, subprocess, sys, time
def fresh():
    os.setsid()
    for s in (signal.SIGINT, signal.SIGHUP, signal.SIGTERM): signal.signal(s, signal.SIG_DFL)
p = subprocess.Popen(sys.argv[2:], stdout=subprocess.PIPE, text=True, preexec_fn=fresh)
for n in range(int(sys.argv[1])):
    line = p.stdout.readline()
    print(line, end="")
    time.sleep(0.3)
    os.killpg(p.pid, signal.SIGINT)
    if sys.argv[1] == "1": time.sleep(0.3); os.killpg(p.pid, signal.SIGINT)
print(p.stdout.read() + str(p.wait()))' "$@"; }
for b in srv srv_open; do
    OUT=$(ctrl_c 3 "$H/$b" 2>&1)
    [ "$OUT" = "up"$'\n'"handled 1"$'\n'"handled 2"$'\n'"handled 3"$'\n'"bye"$'\n'"it ended with 7, after 3; 0"$'\n'"0" ] || fail "$b: three Ctrl-C that a server handles: $OUT"
done
for b in deaf deaf_open; do
    OUT=$(ctrl_c 1 "$H/$b" 2>&1)
    [ "$OUT" = "up"$'\n'"-2" ] || fail "$b: two Ctrl-C and no question: $OUT"
done
# One that answers each and waits for no process: more of them than the bytes that a pipe
# holds, each sent once the one before was answered.
cat > "$H/many.blz" <<'EOF'
import "std/os.blz"

fn main()
    OS.catchInterrupt()?
    println("up")
    Stdout.flush()?
    mut n: i64 = 0
    loop
        if n == 66000 break end
        if OS.interruptedBy() == 2
            n = n + 1
            print("x")
            Stdout.flush()?
        end
    end
    println(n)
end
EOF
both many
for b in many many_open; do
    OUT=$(timeout 120 python3 -c 'import os, select, signal, subprocess, sys
p = subprocess.Popen(sys.argv[1:], stdout=subprocess.PIPE, bufsize=0, preexec_fn=lambda: signal.signal(signal.SIGINT, signal.SIG_DFL))
p.stdout.readline()
for n in range(66000):
    p.send_signal(signal.SIGINT)
    if not select.select([p.stdout], [], [], 20)[0]:
        p.kill(); sys.exit("no answer to interrupt %d" % (n + 1))
    if os.read(p.stdout.fileno(), 1) != b"x": sys.exit("ended at interrupt %d" % (n + 1))
print(p.stdout.read().decode().strip(), p.wait())' "$H/$b" 2>&1)
    [ "$OUT" = "66000 0" ] || fail "$b: 66000 interrupts, each answered: $OUT"
done
# ── 11c. a program ends by a signal, and one that waited ends as the other did ──
{
    printf '%s\n' 'import "std/process.blz"' 'import "std/os.blz"' 'allow proc exec("/bin/sh")' 'allow unsafe'
    cat <<'EOF'

fn main()
    const by: i64 = OS.getArg(ambient, 1).toInt()?
    defer println("no defer runs")
    print("printed")
    if by >= 0 OS.exitBySignal(by) end
    mut c: Command = Command.new(ambient, "/bin/sh")
    c.arg("-c")
    c.arg(f"kill {by} $$")
    const p: Process = c.start(ambient)?
    match p.wait()?
        case ProcessExit.Signalled(signal) => OS.exitBySignal(signal)
        case ProcessExit.Exited(status) => exit(status)
        case ProcessExit.TimedOut => exit(1)
    end
end
EOF
} > "$H/bysig.blz"
both bysig
# how <program> <number>: what it printed, and how it ended as the kernel says it. A
# shell's background job begins with SIGINT ignored, and so would the child sh.
how() { python3 -c 'import resource, signal, subprocess, sys
resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
for s in (signal.SIGINT, signal.SIGQUIT, signal.SIGHUP, signal.SIGTERM): signal.signal(s, signal.SIG_DFL)
p = subprocess.run(sys.argv[1:], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
print(p.stdout, p.returncode)' "$@"; }
for b in bysig bysig_open; do
    for s in 1 2 9 11 15; do
        [ "$(how "$H/$b" $s)" = "printed -$s" ] || fail "$b: ended by signal $s: $(how "$H/$b" $s)"
        [ "$(how "$H/$b" -$s)" = "printed -$s" ] || fail "$b: ended as a program that signal $s ended: $(how "$H/$b" -$s)"
    done
    [ "$(how "$H/$b" 17)" = "printed 145" ] || fail "$b: SIGCHLD ends no program: $(how "$H/$b" 17)"
    OUT=$(python3 -c 'import os, signal, sys
p = os.posix_spawn(sys.argv[1], sys.argv[1:], {})
stopped = os.waitpid(p, os.WUNTRACED)[1]
os.kill(p, signal.SIGCONT)
print("", os.WIFSTOPPED(stopped), os.waitstatus_to_exitcode(os.waitpid(p, 0)[1]))' "$H/$b" 19)
    [ "$OUT" = "printed True 147" ] || fail "$b: SIGSTOP, and then continued: $OUT"
    OUT=$("$H/$b" 65 2>&1); rc=$?
    { [ $rc -ne 0 ] && [[ "$OUT" == *"precondition: signal > 0 and signal <= 64"*"bysig.blz"* ]]; } || fail "$b: 65 is no signal: $rc $OUT"
    # What catches the signal is set aside, and one that was blocked or ignored still ends it.
    [ "$(how sh -c 'trap "" INT; exec "$0" 2' "$H/$b")" = "printed -2" ] || fail "$b: begun ignoring SIGINT: $(how sh -c 'trap "" INT; exec "$0" 2' "$H/$b")"
done
# It needs no more than `exit` does: no right over processes.
cat > "$H/own.blz" <<'EOF'
import "std/os.blz"

allow unsafe

fn main()
    print("printed")
    OS.exitBySignal(15)
end
EOF
both own
for b in own own_open; do
    [ "$(how "$H/$b")" = "printed -15" ] || fail "$b: ends by a signal with unsafe alone: $(how "$H/$b")"
done

# ── 12. begun with its standard streams closed ──
cat > "$H/cl.blz" <<'EOF'
import "std/process.blz"

allow proc exec("/bin/sh")
allow fs path("data/*"), stdio

fn main()
    const f: File = File.openWrite(ambient, "data/cl.txt")?
    println("printed")
    eprintln("told")
    mut c: Command = Command.new(ambient, "/bin/sh")
    c.arg("-c")
    c.arg("echo out; echo err >&2; exit 3")
    c.stdoutTo(f)
    const p: Process = c.start(ambient)?
    println("printed")
    match p.wait()?
        case ProcessExit.Exited(status) => f.writeStr(ambient, f"status {status}")?
        case ProcessExit.Signalled(signal) => f.writeStr(ambient, f"signal {signal}")?
        case ProcessExit.TimedOut => f.writeStr(ambient, "timed out")?
    end
    f.writeStr(ambient, f", what it printed went out: {Stdout.flush().ok}")?
    f.close()?
end
EOF
both cl
for b in cl cl_open; do
    for how in out in err all; do
        rm -f "$RUN/data/cl.txt"
        (
            cd "$RUN" || exit 1
            # Closed inside of timeout: one written in Rust (Ubuntu's) opens /dev/null in each closed place before it starts the program.
            timeout 20 bash -c 'case $1 in out) exec >&- ;; in) exec <&- ;; err) exec 2>&- ;; all) exec <&- >&- 2>&- ;; esac; "$2"' _ "$how" "$H/$b"
        ) > /dev/null 2>&1
        rc=$?
        case $how in out|all) sent=false ;; *) sent=true ;; esac        # as an error, where nobody reads it
        [ $rc = 0 ] && [ "$(cat "$RUN/data/cl.txt")" = "out"$'\n'"status 3, what it printed went out: $sent" ] || fail "$b, its $how closed: status $rc, the file it opened holds: $(cat "$RUN/data/cl.txt")"
    done
done

# ── 13. the limit of a group counts after the program it is headed by has ended ──
cat > "$H/grp.blz" <<'EOF'
import "std/process.blz"
import "std/os.blz"

allow proc exec("/bin/sh")
allow proc exec("/usr/bin/sleep")
allow fs path("grp.pid")

fn main()
    mut c: Command = Command.new(ambient, "/bin/sh")
    c.arg("-c")
    c.arg(OS.getArg(ambient, 1))
    c.ownGroup()
    c.timeout(OS.getArg(ambient, 2).toInt()?)
    match (c.start(ambient)?).wait()?
        case ProcessExit.Exited(status) => println(status)
        case ProcessExit.Signalled(signal) => println(0 - signal)
        case ProcessExit.TimedOut => println("timed out")
    end
end
EOF
both grp
# session <sid>: the processes of that session, as /proc has them (its field 6, after the name in parentheses)
session() { cat /proc/[0-9]*/stat 2>/dev/null | sed 's/ (.*) / - /' | awk -v s="$1" '$5 == s || $6 == s { print $1 }'; }
for b in grp grp_open; do
    rm -f "$RUN/grp.pid"
    OUT=$(cd "$RUN" && "$H/$b" '/usr/bin/sleep 60 > /dev/null 2>&1 & echo $! > grp.pid; exit 4' 1500 2>&1)
    [ "$OUT" = 4 ] || fail "$b: how the head of the group ended: $OUT"
    one=$(cat "$RUN/grp.pid")
    kill -0 "$one" 2>/dev/null || fail "$b: what it started ended with it, before the limit"
    for _ in $(seq 200); do kill -0 "$one" 2>/dev/null || break; sleep 0.05; done
    if kill -0 "$one" 2>/dev/null; then kill -KILL "$one"; fail "$b: what is left of the group runs on after its limit"; fi
    # Nothing left of the group: nothing waits for the limit either.
    (cd "$RUN" && exec setsid "$H/$b" 'exit 0' 60000) > "$TMP/$b.out" 2>&1 &
    sid=$!
    wait "$sid"
    [ "$(cat "$TMP/$b.out")" = 0 ] || fail "$b: $(cat "$TMP/$b.out")"
    for _ in $(seq 100); do [ -z "$(session "$sid")" ] && break; sleep 0.05; done
    [ -z "$(session "$sid")" ] || fail "$b: the process that keeps the limit stays though nothing of the group is left: $(session "$sid")"
done

# ── 14. a name looked up on the PATH: what this user may execute, and what could not be seen ──
mkdir -p "$TMP/p1" "$TMP/p2" "$TMP/p3/tool"
cp /usr/bin/true "$TMP/p1/tool"; chmod 610 "$TMP/p1/tool"       # its group's alone
cp /usr/bin/true "$TMP/p2/tool"
for g in open narrow; do
    {
        printf '%s\n' 'import "std/process.blz"' 'allow env'
        [ $g = narrow ] && echo 'allow fs path("data/**")' || echo 'allow fs'
        printf '%s\n' 'fn main()' '    const at: Result<string> = Command.find(ambient, "tool")' \
            '    if at.ok println(at.value) else println(at.error) end' 'end'
    } > "$H/find_$g.blz"
    both find_$g
done
for b in find_open find_open_open; do
    if [ "$(id -u)" != 0 ]; then
        [ "$(PATH="$TMP/p3:$TMP/p1:$TMP/p2:$PATH" "$H/$b")" = "$TMP/p2/tool" ] || fail "$b: a file this user can't execute is given: $(PATH="$TMP/p3:$TMP/p1:$TMP/p2:$PATH" "$H/$b")"
    fi
    [ "$(PATH="$TMP/none:$TMP/p3" "$H/$b")" = "no program called 'tool' on the PATH" ] || fail "$b: a name that nothing has: $(PATH="$TMP/none:$TMP/p3" "$H/$b")"
done
for b in find_narrow find_narrow_open; do
    WANT="no program called 'tool' found on the PATH: cannot stat '$TMP/p2/tool': outside this program's grant (allow fs path(\"data/**\") in find_narrow.blz)"
    [ "$(cd "$RUN" && PATH="$TMP/p2" "$H/$b")" = "$WANT" ] || fail "$b: a place the grant refuses to look at: $(cd "$RUN" && PATH="$TMP/p2" "$H/$b")"
done

# ── 15. the name of a program and the file it leads to, each held to the grants ──
# Every name ends in `id`: a multicall binary (uutils) runs as its name.
LN="$TMP/ln"
mkdir -p "$LN"/{in/{sub,beside,round,away},out/{deep,back},far,whole}
for d in in out far; do cp /usr/bin/id "$LN/$d/id"; done
ln -s ../id "$LN/in/beside/id"               # leads inside
ln -s ../../out/back/id "$LN/in/round/id"    # leads out, and from there back inside
ln -s ../../in/id "$LN/out/back/id"
ln -s ../../far/id "$LN/in/away/id"          # leads outside
ln -s ../out "$LN/in/dir"
ln -s ../out/deep "$LN/in/deep"
ln -s ../out/id "$LN/whole/id"               # a link that a grant names
ln -s in "$LN/alias"                         # a link to the folder of a pattern
{
    printf '%s\n' 'import "std/process.blz"' "allow proc exec(\"$LN/alias/**\")" "allow proc exec(\"$LN/in/**\")" "allow proc exec(\"$LN/whole/id\")"
    echo "$RUNS"
    printf '%s\n' '' 'fn at(arena: *Arena, name: string) -> string performs proc' "    return run(arena, \"$LN/\".concat(arena, name), \"-u\")" 'end'
    cat <<'EOF'

fn main()
    println(at(ambient, "in/id"))
    println(at(ambient, "in/beside/id"))
    println(at(ambient, "in/round/id"))
    println(at(ambient, "in/sub/../id"))
    println(at(ambient, "in/../in/id"))
    println(at(ambient, "whole/id"))
    println(at(ambient, "alias/id"))
    println(at(ambient, "in/dir/id"))
    println(at(ambient, "in/deep/../../in/id"))
    println(at(ambient, "in/away/id"))
    println(at(ambient, "in/deep/../../far/id"))
    println(at(ambient, "in/dir/../far/id"))
    println(at(ambient, "in/none"))
end
EOF
} > "$H/lnk.blz"
both lnk
for b in lnk lnk_open; do
    "$H/$b" > "$TMP/$b.out" 2>&1
    line() { sed -n "$1p" "$TMP/$b.out"; }
    GRANT="outside this program's grant (allow proc exec(\"$LN/alias/**\"), exec(\"$LN/in/**\"), exec(\"$LN/whole/id\") in lnk.blz)"
    # in/dir/id leads to the file that whole/id does, so a grant names it.
    for k in 1 2 3 4 5 6 7 8 9; do [ "$(line $k)" = "0 $(id -u)" ] || fail "$b: line $k, a program whose name and file are granted: $(line $k)"; done
    [ "$(line 10)" = "error: cannot start '$LN/in/away/id': it leads to '$LN/far/id', $GRANT" ] || fail "$b: a link that leads outside: $(line 10)"
    [ "$(line 11)" = "error: cannot start '$LN/in/deep/../../far/id': $GRANT" ] || fail "$b: a .. that leaves by its text: $(line 11)"
    [ "$(line 12)" = "error: cannot start '$LN/in/dir/../far/id': it leads to '$LN/far/id', $GRANT" ] || fail "$b: a .. behind a link, which leaves where its text stays: $(line 12)"
    [ "$(line 13)" = "error: cannot start '$LN/in/none': No such file or directory" ] || fail "$b: a program that is not there: $(line 13)"
done
# Command.find gives the name on the PATH, a link too, and what starts is judged as above.
{
    printf '%s\n' 'import "std/process.blz"' "allow proc exec(\"$LN/in/**\")" 'allow env, fs'
    echo "$RUNS"
    cat <<'EOF'

fn main()
    const found: Result<string> = Command.find(ambient, "id")
    if found.ok println(run(ambient, found.value, "-u")) else println(found.error) end
end
EOF
} > "$H/look.blz"
both look
for b in look look_open; do
    OUT=$(PATH="$LN/in/beside" "$H/$b" 2>&1)
    [ "$OUT" = "0 $(id -u)" ] || fail "$b: a link on the PATH: $OUT"
    OUT=$(PATH="$LN/in/away" "$H/$b" 2>&1)
    [ "$OUT" = "error: cannot start '$LN/in/away/id': it leads to '$LN/far/id', outside this program's grant (allow proc exec(\"$LN/in/**\") in look.blz)" ] \
        || fail "$b: a link on the PATH that leads outside: $OUT"
done

# ── 16. a script that could not start because of its interpreter names it ──
printf '#! /bin/sh\necho ran\n' > "$RUN/bin/scr"
printf '#!/no/such/interpreter -x\n' > "$RUN/bin/lost"
printf '#!/bin/sh\n' > "$RUN/bin/plain"
chmod +x "$RUN/bin/scr" "$RUN/bin/lost"
for t in alone withsh; do
    {
        printf '%s\n' 'import "std/process.blz"' "allow proc exec(\"$RUN/bin/*\")"
        [ $t = withsh ] && echo 'allow proc exec("/bin/sh")'
        echo "$RUNS"
        echo 'fn main()'
        for p in scr lost plain; do echo "    println(run(ambient, \"$RUN/bin/$p\", \"-\"))"; done
        echo 'end'
    } > "$H/scr_$t.blz"
    both scr_$t
    for b in scr_$t scr_${t}_open; do
        "$H/$b" > "$TMP/$b.out" 2>&1
        WANT="0 ran"
        [ $b = scr_alone ] && [ "${ABI:-0}" -gt 0 ] && WANT="error: cannot start '$RUN/bin/scr': its interpreter '/bin/sh': outside this program's grant (allow proc exec(\"$RUN/bin/*\") in scr_alone.blz)"
        [ "$(sed -n 1p "$TMP/$b.out")" = "$WANT" ] || fail "$b: a script: $(sed -n 1p "$TMP/$b.out")"
        [ "$(sed -n 2p "$TMP/$b.out")" = "error: cannot start '$RUN/bin/lost': its interpreter '/no/such/interpreter': No such file or directory" ] || fail "$b: a script whose interpreter is not there: $(sed -n 2p "$TMP/$b.out")"
        [ "$(sed -n 3p "$TMP/$b.out")" = "error: cannot start '$RUN/bin/plain': Permission denied" ] || fail "$b: a script nobody may execute: $(sed -n 3p "$TMP/$b.out")"
    done
done
echo "PASS api_test_contain_exec.sh"
