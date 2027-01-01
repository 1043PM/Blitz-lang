#!/usr/bin/env bash
# Containment by default (R73 C.2; lib/preamble.h, "Containment"): a
# binary installs the grant its certificate states before the entry's first
# line, and the kernel holds it there. One block per rule, each with the input
# of the next shape beside it:
#   1. the layer is a field (D2): BLITZ_CONTAIN_REPORT names what was installed
#      — `landlock+seccomp` where the kernel has both — and a program that
#      performs `proc` and reaches no `@exec` leaf (it starts nothing) installs
#      the same layer as any other (one whose `exec(...)` grants name its
#      programs: test/api_test_contain_exec.sh);
#   2. non-vacuity: the SAME C built uncontained (-DBLITZ_UNCONTAINED) reads a
#      file outside its grant, through a call no leaf check sees (an injected
#      fopen), that the contained build's kernel refuses;
#   3. a value (§3.4): a refused path is an Error naming the grant — the leaf
#      check's (C.3, test/api_test_contain_leaf.sh has its grid), the same in
#      both builds, and the kernel's for a leaf call that reaches it with no
#      grant on its call path; a path in the grant reads; a path in the grant
#      refused by its own mode says so, and not that the grant refused it;
#   4. a write grant's directory is made at startup — that directory only — and
#      a write that escapes it is an Error naming the grant; and each pattern
#      of a file holds the rights of the calls whose value can match it, so a
#      pattern only read beside a written one gets no write right (4b);
#   5. a defect (§3.4, D3): a leaf whose effect the grant lacks stops before its
#      system call, through a call the compiler never saw (an injected call into
#      a library unit compiled apart from the entry — a function dead in the
#      entry's own source has no body in its binary, src/codegen_reach.blz);
#   6. the allowlist (§3.3): with no `net`, socket() fails for every domain,
#      AF_UNIX included; with no `proc`, fork and execve fail, and stay failing
#      in a program that spawns threads, which still runs; io_uring never;
#   7. tests (§3.6): each `test` block installs its own grant in the child the
#      harness forks for it, and a test that cannot have a child FAILS;
#   8. a program that performs `net` runs contained, with socket() allowed.
# Rows that need Landlock are skipped, saying so, on a kernel without it.
# EVIDENCE(readme-kernel-holds): the kernel refuses what the grant leaves out, opening and changing files among it, through C the compiler never saw
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$REPO" || fail "cannot cd to the repo"
. "$REPO/tools/unchecked.sh"
[ "$(uname -s)" = Linux ] || { blz_not_here "api_test_contain.sh" "Linux, and this is $(uname -s)"; }

# build <name> [extra gcc flags…]: $TMP/<name>.blz → $TMP/<name>
build() {
    local n="$1"; shift
    "$BLITZC" "$TMP/$n.blz" "$TMP/$n.c" > "$TMP/$n.fe" 2>&1 || { cat "$TMP/$n.fe"; fail "$n: the front end rejected it"; }
    gcc "$@" $BLZ_CSEM -I "$REPO/lib" "$TMP/$n.c" -o "$TMP/$n" -O0 -lm -w || fail "$n: gcc rejected it"
}
# inject <name> <C statements>: the statements run in `main` right after the grant is installed
inject() {
    local n="$1" code="$2"
    grep -q '__blitz_contain_install(&__blitz_contain_main);' "$TMP/$n.c" || fail "$n: main installs no grant"
    # ENVIRON, not -v: awk would turn the C's own `\n` escapes into newlines.
    CODE="$code" awk '{ print } /__blitz_contain_install\(&__blitz_contain_main\);/ { print ENVIRON["CODE"] }' "$TMP/$n.c" > "$TMP/$n.inj.c"
    gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/$n.inj.c" -o "$TMP/$n" -O0 -lm -w || fail "$n: gcc rejected the injected C"
}
RUN="$TMP/run"
mkdir -p "$RUN/data"
echo hello > "$RUN/data/x.txt"
echo SECRET > "$RUN/secret.txt"
report() { grep -o -m1 "\"$2\":[^,}]*" "$1" | cut -d: -f2 | tr -d '"'; }

# ── 1. the layer ──
cat > "$TMP/pure.blz" <<'EOF'
fn main()
    println("pure")
end
EOF
build pure
(cd "$RUN" && BLITZ_CONTAIN_REPORT="$TMP/pure.rep" "$TMP/pure") > "$TMP/pure.out" || fail "a pure program does not run contained"
[ "$(cat "$TMP/pure.out")" = pure ] || fail "pure printed: $(cat "$TMP/pure.out")"
ABI=$(report "$TMP/pure.rep" landlock_abi)
LAYER=$(report "$TMP/pure.rep" kernel)
if [ "${ABI:-0}" -gt 0 ]; then
    [ "$LAYER" = landlock+seccomp ] || fail "a pure program on Landlock ABI $ABI installed '$LAYER'"
    HAVE_LL=1
else
    [ "$LAYER" = seccomp ] || fail "a pure program on a kernel without Landlock installed '$LAYER'"
    HAVE_LL=0
    blz_part_not_here "rows 2-4 of api_test_contain.sh" "a kernel with Landlock"
fi
[ "$(report "$TMP/pure.rep" syscalls)" -gt 10 ] || fail "the pure program's allowlist is empty: $(cat "$TMP/pure.rep")"
# `proc` with no `@exec` leaf on its paths: it waits for a program it never started,
# so it starts nothing, and is held to the allowlist like the pure program.
cat > "$TMP/proc.blz" <<'EOF'
import "std/process.blz"

struct Unopened
    p: Process
end

fn main()
    const none: Unopened = Unopened {}
    const r: Result<ProcessExit> = none.p.wait()
    println(r.error)
end
EOF
build proc
(cd "$RUN" && BLITZ_CONTAIN_REPORT="$TMP/proc.rep" "$TMP/proc") > "$TMP/proc.out" || fail "a program that performs proc does not run"
[ "$(cat "$TMP/proc.out")" = "no program was started: this Process holds none" ] || fail "proc printed: $(cat "$TMP/proc.out")"
[ "$(report "$TMP/proc.rep" kernel)" = "$LAYER" ] || fail "a program that performs proc and starts nothing installed '$(report "$TMP/proc.rep" kernel)', not '$LAYER'"

# ── 2. non-vacuity: the same C, uncontained, reads what the contained build refuses ──
cat > "$TMP/reader.blz" <<'EOF'
allow fs path("data/**")

fn show(arena: *Arena, path: string)
    const r: Result<string> = File.read(arena, path)
    if r.ok
        print(f"{path}: {r.value}")
    else
        println(f"{path}: {r.error}")
    end
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    show(&arena, "data/x.txt")
    show(&arena, "data/".concat(&arena, "../secret.txt"))
    show(&arena, "data/locked.txt")
end
EOF
# Before main's own frame links its grant: a raw fopen, which no leaf check
# sees, and a call of the leaf with no grant on its call path, which only the
# kernel can refuse.
RAW='    { FILE* __f = fopen("data/../secret.txt", "r"); char __b[16] = {0}; if (__f) { if (fgets(__b, sizeof __b, __f) == NULL) __b[0] = 0; fclose(__f); } printf("raw: %s\n", __f ? __b : "refused"); }
    { Arena __a = Arena_new(4096); Result_string __r = File_read(&__a, String_from("data/../secret.txt")); printf("leaf: %.*s\n", (int)(__r.ok ? BLZ_LEN(__r.value) : BLZ_LEN(__r.error)), (char*)(__r.ok ? __r.value.data : __r.error.data)); }'
if [ "$HAVE_LL" = 1 ]; then
    echo locked > "$RUN/data/locked.txt"; chmod 000 "$RUN/data/locked.txt"
    build reader
    inject reader "$RAW"
    cp "$TMP/reader" "$TMP/reader_contained"
    build reader -DBLITZ_UNCONTAINED
    CODE="$RAW" awk '{ print } /__blitz_contain_install\(&__blitz_contain_main\);/ { print ENVIRON["CODE"] }' "$TMP/reader.c" > "$TMP/reader.inj.c"
    gcc -DBLITZ_UNCONTAINED $BLZ_CSEM -I "$REPO/lib" "$TMP/reader.inj.c" -o "$TMP/reader_uncontained" -O0 -lm -w || fail "reader: gcc rejected the injected uncontained C"
    (cd "$RUN" && "$TMP/reader_uncontained") > "$TMP/u.out" 2>&1 || fail "the uncontained reader failed: $(cat "$TMP/u.out")"
    (cd "$RUN" && "$TMP/reader_contained") > "$TMP/c.out" 2>&1 || fail "the contained reader failed: $(cat "$TMP/c.out")"
    grep -qxF 'raw: SECRET' "$TMP/u.out" || fail "the uncontained build did not read the secret — the row would be vacuous: $(cat "$TMP/u.out")"
    grep -qxF 'raw: refused' "$TMP/c.out" || fail "the contained build's kernel let a raw open outside the grant through: $(cat "$TMP/c.out")"
    # ── 3. a value naming the grant; the grant's own files read; a file's mode is not the grant ──
    for out in "$TMP/c.out" "$TMP/u.out"; do
        grep -qxF "data/../secret.txt: open 'data/../secret.txt': outside this program's grant (allow fs path(\"data/**\") in $TMP/reader.blz)" "$out" \
            || fail "the leaf check did not refuse the secret as a value naming the grant ($(basename "$out")): $(cat "$out")"
        grep -qxF 'data/x.txt: hello' "$out" || fail "a build did not read its own grant: $(cat "$out")"
    done
    grep -qxF "leaf: open 'data/../secret.txt': outside this program's grant (allow fs path(\"data/**\") in $TMP/reader.blz)" "$TMP/c.out" \
        || fail "the kernel's refusal of a leaf call with no grant on its path was not a value naming the grant: $(cat "$TMP/c.out")"
    grep -qxF 'leaf: SECRET' "$TMP/u.out" || fail "the uncontained leaf call with no grant on its path did not read: $(cat "$TMP/u.out")"
    if [ "$(id -u)" != 0 ]; then
        grep -qxF "data/locked.txt: cannot open 'data/locked.txt': Permission denied" "$TMP/c.out" \
            || fail "a file the grant covers, refused by its own mode, was not reported as the leaf's own failure: $(cat "$TMP/c.out")"
    fi
    chmod 600 "$RUN/data/locked.txt"
fi

# ── 4. a write grant's directory is made at startup, and only it ──
cat > "$TMP/writer.blz" <<'EOF'
allow fs path("out/**")

fn save(path: string)
    print(path)
    print(": ")
    match File.write(path, "x")
        case Ok => println("written")
        case Error(why) => println(why)
    end
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    save("out/a.txt")
    save("out/".concat(&arena, "../escape.txt"))
end
EOF
if [ "$HAVE_LL" = 1 ]; then
    build writer
    rm -rf "$RUN/out"
    (cd "$RUN" && "$TMP/writer") > "$TMP/w.out" 2>&1 || fail "the writer failed: $(cat "$TMP/w.out")"
    grep -qxF 'out/a.txt: written' "$TMP/w.out" || fail "a write in the grant's directory, made at startup, failed: $(cat "$TMP/w.out")"
    grep -qxF "out/../escape.txt: open 'out/../escape.txt': outside this program's grant (allow fs path(\"out/**\") in $TMP/writer.blz)" "$TMP/w.out" \
        || fail "a write escaping the grant was not refused as a value naming it: $(cat "$TMP/w.out")"
    [ ! -e "$RUN/escape.txt" ] || fail "the escaping write landed"
    [ "$(ls "$RUN/out")" = a.txt ] || fail "the grant's directory holds: $(ls "$RUN/out")"
fi

# ── 4b. each pattern holds the rights of the calls whose value can match it ──
# One file grants `in/*` and `out/*`; the program only reads `in/` and writes
# `out/`. `in/` gets the read rights alone — its directory is not made at
# startup, and a write into it the leaf check never sees (an injected fopen)
# is refused by the kernel — while `out/` is made and written. The same C
# built -DBLITZ_UNCONTAINED writes into `in/` (non-vacuity).
cat > "$TMP/inout.blz" <<'EOF'
allow fs path("in/*")
allow fs path("out/*")

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    const body: string = File.read(&arena, "in/a.txt") ?? "missing"
    match File.write("out/b.txt", body)
        case Ok => println("out: written")
        case Error(why) => println(why)
    end
end
EOF
if [ "$HAVE_LL" = 1 ]; then
    build inout
    grep -qF '{ "in/*", ' "$TMP/inout.c" || fail "inout: no table row for in/*"
    ROW_IN=$(grep -F '{ "in/*", ' "$TMP/inout.c")
    ROW_OUT=$(grep -F '{ "out/*", ' "$TMP/inout.c")
    grep -q 'File_write' <<< "$ROW_IN" && fail "in/*, only read, holds a writing leaf's rights: $ROW_IN"
    grep -q '__BLZ_FS_File_write' <<< "$ROW_OUT" || fail "out/* lacks the writing leaf's rights: $ROW_OUT"
    INJ='{ FILE* f = fopen("in/z.txt", "w"); if (f) { fclose(f); printf("in: written\n"); } else printf("in: %s\n", strerror(errno)); }'
    inject inout "$INJ"
    rm -rf "$RUN/in" "$RUN/out"
    (cd "$RUN" && "$TMP/inout") > "$TMP/io.out" 2>&1 || fail "inout failed: $(cat "$TMP/io.out")"
    [ ! -e "$RUN/in" ] || fail "a pattern its program only reads had its directory made at startup"
    mkdir -p "$RUN/in"; echo payload > "$RUN/in/a.txt"
    (cd "$RUN" && "$TMP/inout") > "$TMP/io.out" 2>&1 || fail "inout failed: $(cat "$TMP/io.out")"
    grep -qxF 'in: Permission denied' "$TMP/io.out" || fail "the kernel let a write into a read-only pattern through: $(cat "$TMP/io.out")"
    grep -qxF 'out: written' "$TMP/io.out" || fail "the written pattern refused its write: $(cat "$TMP/io.out")"
    [ "$(cat "$RUN/out/b.txt")" = payload ] || fail "out/b.txt holds: $(cat "$RUN/out/b.txt")"
    gcc -DBLITZ_UNCONTAINED $BLZ_CSEM -I "$REPO/lib" "$TMP/inout.inj.c" -o "$TMP/inout_open" -O0 -lm -w || fail "uncontained inout"
    rm -f "$RUN/in/z.txt"
    (cd "$RUN" && "$TMP/inout_open") > "$TMP/io_open.out" 2>&1 || fail "uncontained inout failed: $(cat "$TMP/io_open.out")"
    grep -qxF 'in: written' "$TMP/io_open.out" || fail "uncontained, the injected write into in/ failed: $(cat "$TMP/io_open.out")"
    rm -rf "$RUN/in" "$RUN/out"
fi

# ── 5. a defect: a leaf whose effect the grant lacks stops before its system call ──
cat > "$TMP/dead.blz" <<'EOF'
fn sneak(arena: *Arena) -> string performs fs
    return File.read(arena, "secret.txt") ?? "unread"
end

fn main()
    println("main is pure")
end
EOF
build dead
grep -qE '^string (__blitz_own_)?sneak\(.*\) \{$' "$TMP/dead.c" && fail "dead: a function nothing calls was emitted"
# The same function compiled as a library's `pub` root, its definition spliced
# into the contained entry ahead of `main` (two units cannot be linked: each
# carries the runtime), and called from a site the compiler never saw.
sed 's/^fn sneak/pub fn sneak/; /^fn main/,$d' "$TMP/dead.blz" > "$TMP/sneak.blz"
"$BLITZC" "$TMP/sneak.blz" "$TMP/sneak.c" > "$TMP/sneak.fe" 2>&1 || { cat "$TMP/sneak.fe"; fail "sneak: the front end rejected the library unit"; }
awk '/^string sneak\(.*\) \{$/ { on = 1 } on { print } on && /^}$/ { exit }' "$TMP/sneak.c" > "$TMP/sneak.def"
grep -q 'File_read' "$TMP/sneak.def" || fail "sneak: the library unit has no body for its pub function"
CODE='    { Arena __a = Arena_new(4096); string __s = sneak(&__a); printf("read: %.*s\n", (int)BLZ_LEN(__s), (char*)__s.data); }' \
    awk -v def="$TMP/sneak.def" '/^int main\(/ { while ((getline l < def) > 0) print l } { print } /__blitz_contain_install\(&__blitz_contain_main\);/ { print ENVIRON["CODE"] }' "$TMP/dead.c" > "$TMP/dead.inj.c"
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/dead.inj.c" -o "$TMP/dead" -O0 -lm -w || fail "dead: gcc rejected the injected C"
OUT=$(cd "$RUN" && "$TMP/dead" 2>&1); RC=$?
[ "$RC" -eq 1 ] || fail "a leaf whose effect the grant lacks did not stop (exit $RC): $OUT"
grep -qF "containment: File.read — the grant of main has no 'fs' (see blz doc $TMP/dead.blz; kernel containment: $LAYER)" <<< "$OUT" \
    || fail "the D3 stop does not name the leaf, the effect and the layer: $OUT"
grep -qF 'read:' <<< "$OUT" && fail "the leaf ran before the stop: $OUT"

# ── 6. the allowlist: no net, no new process, no io_uring — and threads still run ──
PROBES='    { errno = 0; long r = syscall(__NR_socket, 1, 1, 0); printf("socket(AF_UNIX) %ld %d\n", r, errno); }
    { errno = 0; long r = syscall(__NR_socket, 2, 1, 0); printf("socket(AF_INET) %ld %d\n", r, errno); }
    { errno = 0; long r = syscall(__NR_io_uring_setup, 1, (void*)0); printf("io_uring_setup %ld %d\n", r, errno); }
    { fflush(stdout); errno = 0; pid_t p = fork(); if (p == 0) _exit(0); printf("fork %d %d\n", p < 0 ? -1 : 0, errno); }
    { char* av[] = { "/bin/true", NULL }; errno = 0; execv("/bin/true", av); printf("execv %d\n", errno); }'
inject pure "$PROBES"
OUT=$(cd "$RUN" && "$TMP/pure" 2>&1) || fail "the probed pure program failed: $OUT"
for want in 'socket(AF_UNIX) -1 38' 'socket(AF_INET) -1 38' 'io_uring_setup -1 38' 'fork -1 38' 'execv 38'; do
    grep -qxF "$want" <<< "$OUT" || fail "the allowlist of a pure program let through what '$want' expects refused: $OUT"
done
# Changing a file is none of the pure program's effects: each call is refused and
# the files stand as they were.
CHANGES='    { extern int chmod(const char*, unsigned); extern int utime(const char*, const void*);
      printf("chmod %s\n", chmod("kept", 0777) ? "refused" : "done"); printf("utime %s\n", utime("kept", 0) ? "refused" : "done");
      printf("truncate %s\n", truncate("kept", 0) ? "refused" : "done"); printf("rename %s\n", rename("kept", "moved") ? "refused" : "done");
      printf("unlink %s\n", unlink("kept") ? "refused" : "done"); printf("mkdir %s\n", mkdir("made", 0700) ? "refused" : "done"); }'
inject pure "$CHANGES"
echo kept > "$RUN/kept"; chmod 600 "$RUN/kept"
OUT=$(cd "$RUN" && "$TMP/pure" 2>&1) || fail "the pure program that tries to change files failed: $OUT"
for call in chmod utime truncate rename unlink mkdir; do
    grep -qxF "$call refused" <<< "$OUT" || fail "a pure program changed the file system by $call: $OUT"
done
[ "$(stat -c '%a %s' "$RUN/kept" 2>/dev/null)" = '600 5' ] && [ ! -e "$RUN/moved" ] && [ ! -e "$RUN/made" ] || fail "a refused call changed a file: $OUT"
cat > "$TMP/threads.blz" <<'EOF'
fn work(n: i64) -> Result<void> performs sync
    print("task ")
    println(n)
    return Ok()
end

fn main()
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    spawn(&arena) work(7)
end
EOF
build threads
inject threads "$PROBES"
OUT=$(cd "$RUN" && BLITZ_CONTAIN_REPORT="$TMP/threads.rep" "$TMP/threads" 2>&1) || fail "a program that spawns does not run contained: $OUT"
grep -qxF 'task 7' <<< "$OUT" || fail "the spawned task did not run under the allowlist: $OUT"
grep -qxF 'fork -1 38' <<< "$OUT" || fail "a program that spawns threads could fork a process: $OUT"
grep -qxF 'execv 38' <<< "$OUT" || fail "a program that spawns threads could execute a program: $OUT"

# ── 7. a test block runs contained, in its own child, under its own grant ──
cat > "$TMP/tests.blz" <<'EOF'
allow fs path("data/*")

test "reads its grant"
    const s: string = File.read(ambient, "data/x.txt")?
    assertEq(s, "hello\n")?
end

test "touches nothing"
    assertTrue(true)?
end
EOF
build tests
OUT=$(cd "$RUN" && BLITZ_CONTAIN_REPORT="$TMP/tests.rep" "$TMP/tests" 2>&1) || fail "a contained test file failed: $OUT"
[ "$(grep -c '"entry":"test ' "$TMP/tests.rep")" = 2 ] || fail "each test did not install its own grant: $(cat "$TMP/tests.rep")"
grep -qF '"entry":"main"' "$TMP/tests.rep" && fail "the harness's own process installed a grant: $(cat "$TMP/tests.rep")"
OUT=$(cd "$RUN" && ulimit -u 1 2> /dev/null && exec "$TMP/tests" 2>&1)
if grep -qF 'none could be made here' <<< "$OUT"; then
    grep -qF 'test reads its grant ... FAILED: containment: test "reads its grant" runs contained, in a process of its own, and none could be made here' <<< "$OUT" \
        || fail "a test that could not fork did not fail naming containment: $OUT"
else
    echo "note: RLIMIT_NPROC did not stop fork here (root, or no limit) — the no-child row is not exercised"
fi

# ── 8. a program that performs net runs contained ──
cat > "$TMP/net.blz" <<'EOF'
import "std/net.blz"

allow net host("127.0.0.1")

fn main()
    const s: i64 = Net.socket()?
    Net.bind(s, "127.0.0.1", 0)?
    Net.listen(s, 1)?
    const port: i64 = Net.localPort(s)?
    println(port > 0)
    Net.close(s)?
end
EOF
build net
OUT=$(cd "$RUN" && BLITZ_CONTAIN_REPORT="$TMP/net.rep" "$TMP/net" 2>&1) || fail "a net program does not run contained: $OUT"
[ "$OUT" = true ] || fail "the net program printed: $OUT"
[ "$(report "$TMP/net.rep" kernel)" = "$LAYER" ] || fail "the net program installed '$(report "$TMP/net.rep" kernel)', not '$LAYER'"
[ "$(report "$TMP/net.rep" syscalls)" -gt "$(report "$TMP/pure.rep" syscalls)" ] || fail "the net program's allowlist is no larger than a pure one's"

echo "PASS api_test_contain.sh (layer $LAYER; allowlist: pure $(report "$TMP/pure.rep" syscalls), net $(report "$TMP/net.rep" syscalls), threads $(report "$TMP/threads.rep" syscalls) calls)"
