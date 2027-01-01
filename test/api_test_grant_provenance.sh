#!/usr/bin/env bash
# A capability grant confines: every argument that reaches a parameter marked
# `@path` / `@host` is judged by where its value comes from.
#
#   (i)   known at compile time        → the caller's file grants (E003)
#   (ii)  the enclosing function's own parameter, passed on as it came in →
#         it carries the mark, so its callers are judged: inferred on a
#         private function (src/tc_marks.blz), written on a `pub` one —
#         unwritten there, E_GRANT_UNMARKED names the mark, in this file or
#         another
#   (iii) anything else, computed at run time → judged by the std leaf that
#         takes it, before its system call, against every grant of the kind on
#         the call path: outside them, an Error naming the grant (R73
#         §3.4, §3.5); unconstrained when no file on the path has one
#         (test/api_test_grant_travel.sh: the path crossing files)
#
# Each case below compiled before (and the two run-time ones deleted the file).
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="$1"
ROOT="$(pwd)"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_grant_provenance.XXXXXX")
trap 'rm -rf "$DIR"' EXIT
. "$ROOT/tools/cflags.sh"
fail=0

rejects() {
    local rc=0 out
    out=$("$BLITZC" run "$DIR/$1.blz" "$DIR/$1.c" 2>&1) || rc=$?
    if [ "$rc" -eq 0 ] || ! grep -qF "$2" <<< "$out"; then
        echo "FAIL: $1: expected '$2'"; echo "$out"; fail=1
    fi
}

# runs <name> <want-exit> <stderr text or ""> : compile, link, run in $DIR.
runs() {
    local rc=0 out
    out=$("$BLITZC" run "$DIR/$1.blz" "$DIR/$1.c" 2>&1) || rc=$?
    if [ "$rc" -ne 0 ]; then echo "FAIL: $1 must compile:"; echo "$out"; fail=1; return; fi
    gcc $BLZ_CSEM -I "$ROOT/lib" "$DIR/$1.c" -o "$DIR/$1" -lm -w
    rc=0
    (cd "$DIR" && "./$1" > "$1.out" 2> "$1.run") || rc=$?
    if [ "$rc" -ne "$2" ] || { [ -n "$3" ] && ! grep -qF "$3" "$DIR/$1.run"; }; then
        echo "FAIL: $1: want exit $2 and '$3', got exit $rc:"; cat "$DIR/$1.run"; fail=1
    fi
}

mkdir -p "$DIR/secret" "$DIR/data"
: > "$DIR/secret/key.txt"
: > "$DIR/secret/b.txt"

# (ii) A private wrapper carries the mark its body passes its parameter on to,
# so a literal laundered through it is judged where it is written.
cat > "$DIR/launder.blz" <<'EOF'
allow fs path("data/*")

fn wipe(t: string) -> Result<void> performs fs
    File.remove(t)?
    return Ok()
end

fn main()
    wipe("secret/key.txt")?
end
EOF
rejects launder "launder.blz:9: E003: path 'secret/key.txt'"

# ...and across files, where the wrapper's own file has no grant at all.
cat > "$DIR/helper.blz" <<'EOF'
fn wipe(t: string) -> Result<void> performs fs
    File.remove(t)?
    return Ok()
end
EOF
cat > "$DIR/cross.blz" <<'EOF'
import "helper.blz"

allow fs path("data/*")

fn main()
    wipe("secret/key.txt")?
end
EOF
rejects cross "cross.blz:6: E003: path 'secret/key.txt'"

# Through a chain of three private wrappers, declared callee-last so each body
# is walked before the wrapper it calls: the mark is a fixpoint, not source order.
cat > "$DIR/chain.blz" <<'EOF'
allow fs path("data/*")

fn main()
    outer("secret/key.txt")?
end

fn outer(a: string) -> Result<void> performs fs
    middle(a)?
    return Ok()
end

fn middle(b: string) -> Result<void> performs fs
    inner(b)?
    return Ok()
end

fn inner(c: string) -> Result<void> performs fs
    File.remove(c)?
    return Ok()
end
EOF
rejects chain "chain.blz:4: E003: path 'secret/key.txt'"

# Mutual recursion settles on the mark its one leaf supplies.
cat > "$DIR/recursion.blz" <<'EOF'
allow fs path("data/*")

fn ping(p: string, n: i64) -> Result<void> performs fs
    if n == 0
        File.remove(p)?
        return Ok()
    end
    pong(p, n - 1)?
    return Ok()
end

fn pong(q: string, n: i64) -> Result<void> performs fs
    ping(q, n)?
    return Ok()
end

fn main()
    pong("secret/key.txt", 3)?
end
EOF
rejects recursion "recursion.blz:18: E003: path 'secret/key.txt'"

# A `pub` wrapper's marks are its published surface: written, and named.
cat > "$DIR/pubwipe.blz" <<'EOF'
pub fn wipe(t: string) -> Result<void> performs fs
    File.remove(t)?
    return Ok()
end

fn main()
end
EOF
rejects pubwipe "pubwipe.blz:2: E_GRANT_UNMARKED: \`t\` is a parameter of the \`pub\` function 'wipe' and reaches the path parameter of 'File_remove' as it came in; a \`pub\` function's marks are its published surface, so they are written — mark \`t\` with \`@path(t)\`"

# A host is judged the same way.
cat > "$DIR/host.blz" <<'EOF'
import "std/net.blz"

pub fn open_on(h: string) -> Result<void> performs net
    Net.bind(3, h, 80)?
    return Ok()
end

fn main()
end
EOF
rejects host "mark \`h\` with \`@host(h)\`"

# One parameter carries one grant kind: reaching a path and a host is refused.
cat > "$DIR/conflict.blz" <<'EOF'
import "std/net.blz"

fn both(a: *Arena, s: string) -> Result<void> performs fs, net
    _ = File.exists(a, s)?
    Net.bind(3, s, 80)?
    return Ok()
end

fn main()
end
EOF
rejects conflict "E_GRANT_UNMARKED: \`s\` is a parameter of 'both' that carries @path(s) and also reaches the host parameter of 'Net_bind'"

# A generic function's marks are those its template body gives it.
cat > "$DIR/generic.blz" <<'EOF'
allow fs path("data/*")

generic fn probe_or<T>(a: *Arena, p: string, fallback: T) -> T performs fs
    if File.exists(a, p) ?? false return fallback end
    return fallback
end

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    println(probe_or<i64>(&a, "secret/key.txt", 1))
end
EOF
rejects generic "generic.blz:11: E003: path 'secret/key.txt'"

cat > "$DIR/pubgeneric.blz" <<'EOF'
pub generic fn probe_or<T>(a: *Arena, p: string, fallback: T) -> T performs fs
    if File.exists(a, p) ?? false return fallback end
    return fallback
end

fn main()
end
EOF
rejects pubgeneric "\`p\` is a parameter of the \`pub\` function 'probe_or' and reaches the path parameter of 'File_exists'"

# Every call spelling presents the same argument for the inferred slot: the
# receiver form of a private method, and a pipeline's piped value.
cat > "$DIR/spellings.blz" <<'EOF'
allow fs path("data/*")

struct Store
    root: i64
end

fn Store_wipe(s: *Store, dst: string) -> Result<void> performs fs
    File.remove(dst)?
    return Ok()
end

fn probe(a: *Arena, t: string) -> Result<bool> performs fs
    return File.exists(a, t)
end

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    mut st = Store { root: 1 }
    st.wipe("secret/a.txt")?
    const ok: Result<bool> = "secret/b.txt" |> probe(&a)
    println(ok.ok)
end
EOF
rejects spellings "spellings.blz:20: E003: path 'secret/a.txt'"
rejects spellings "spellings.blz:21: E003: path 'secret/b.txt'"

# A spawn worker's parameter passed on is inferred like any function's.
cat > "$DIR/spawned.blz" <<'EOF'
allow fs path("data/*")

fn worker(t: string) -> Result<void> performs fs
    File.remove(t)?
    return Ok()
end

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    spawn(&a) worker("secret/key.txt")
end
EOF
rejects spawned "spawned.blz:11: E003: path 'secret/key.txt'"

# With no `allow` line anywhere, the private wrapper compiles and runs.
cat > "$DIR/load.blz" <<'EOF'
fn load(a: *Arena, path: string) -> Result<string>
    return File.read(a, path)
end

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    println(load(&a, "data/none.txt") ?? "missing")
end
EOF
runs load 0 ""
[ "$(cat "$DIR/load.out")" = "missing" ] || { echo "FAIL: load: $(cat "$DIR/load.out")"; fail=1; }

# Marked, the obligation moves to the callers: the literal is judged there.
cat > "$DIR/marked.blz" <<'EOF'
allow fs path("data/*")

@path(t)
fn wipe(t: string) -> Result<void> performs fs
    File.remove(t)?
    return Ok()
end

fn main()
    wipe("secret/key.txt")?
end
EOF
rejects marked "marked.blz:10: E003: path 'secret/key.txt'"

# A pipeline's piped value fills the marked slot like a written argument.
cat > "$DIR/piped.blz" <<'EOF'
allow fs path("data/*")

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    const ok: Result<bool> = "secret/key.txt" |> File.exists(&a)
    println(ok.ok)
end
EOF
rejects piped "E003: path 'secret/key.txt'"

# (iii) A path computed at run time is judged by the leaf, which refuses it
# before its system call, as an Error naming the grant: the file survives.
cat > "$DIR/runtime.blz" <<'EOF'
allow fs path("data/*")

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    const dir: string = "sec".concat(&a, "ret")
    File.remove(dir.concat(&a, "/b.txt"))?
end
EOF
runs runtime 1 "remove 'secret/b.txt': outside this program's grant (allow fs path(\"data/*\") in "
grep -qF "runtime.blz)" "$DIR/runtime.run" || { echo "FAIL: runtime: the refusal does not name the granting file"; fail=1; }
[ -e "$DIR/secret/b.txt" ] || { echo "FAIL: runtime: secret/b.txt was removed"; fail=1; }

# A marked parameter the body reassigns no longer carries its caller's value.
cat > "$DIR/reassigned.blz" <<'EOF'
allow fs path("data/*")

@path(t)
fn wipe(t: string) -> Result<void> performs fs
    t = "secret/key.txt"
    File.remove(t)?
    return Ok()
end

fn main()
    wipe("data/x.txt")?
end
EOF
runs reassigned 1 "remove 'secret/key.txt': outside this program's grant (allow fs path(\"data/*\")"
[ -e "$DIR/secret/key.txt" ] || { echo "FAIL: reassigned: secret/key.txt was removed"; fail=1; }

# Unmarked and reassigned, the parameter is computed: nothing is inferred, the
# caller's literal compiles, and the leaf refuses the value at run time.
cat > "$DIR/computed.blz" <<'EOF'
allow fs path("data/*")

fn wipe(a: *Arena, t: string) -> Result<void> performs fs
    t = t.concat(a, "")
    File.remove(t)?
    return Ok()
end

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    wipe(&a, "secret/key.txt")?
end
EOF
runs computed 1 "remove 'secret/key.txt': outside this program's grant (allow fs path(\"data/*\")"
[ -e "$DIR/secret/key.txt" ] || { echo "FAIL: computed: secret/key.txt was removed"; fail=1; }

# An unmarked closure capture is inferred like a direct use.
cat > "$DIR/closure_inferred.blz" <<'EOF'
allow fs path("data/*")

fn each(n: i64, body: fn(i64) -> bool) -> bool
    return body(n)
end

fn probe(a: *Arena, t: string) -> bool performs fs
    return each(1, fn(k: i64) -> bool
        return File.exists(a, t) ?? false
    end)
end

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    println(probe(&a, "secret/key.txt"))
end
EOF
rejects closure_inferred "closure_inferred.blz:16: E003: path 'secret/key.txt'"

# A closure capturing a marked parameter passes it on; a closure's own
# parameter is a value computed at run time.
cat > "$DIR/closure.blz" <<'EOF'
allow fs path("data/*")

fn each(n: i64, body: fn(i64) -> bool) -> bool
    return body(n)
end

fn each_name(name: string, body: fn(string) -> bool) -> bool
    return body(name)
end

@path(t)
fn probe(a: *Arena, t: string) -> bool performs fs
    return each(1, fn(k: i64) -> bool
        return File.exists(a, t) ?? false
    end)
end

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    println(probe(&a, "data/a.txt"))
    const ap: *Arena = &a
    println(each_name("secret/key.txt", fn(p: string) -> bool
        const r: Result<bool> = File.exists(ap, p)
        if r.ok == false eprintln(r.error) end
        return r.ok
    end))
end
EOF
runs closure 0 "cannot stat 'secret/key.txt': outside this program's grant (allow fs path(\"data/*\")"
[ "$(cat "$DIR/closure.out")" = "$(printf 'false\nfalse')" ] || { echo "FAIL: closure: the captured marked parameter did not pass, or the refusal was not a value: $(cat "$DIR/closure.out")"; fail=1; }

# In a file with no grant of the kind, a computed value is unconstrained.
cat > "$DIR/nogrant.blz" <<'EOF'
allow fs

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    println(File.exists(&a, "sec".concat(&a, "ret/key.txt"))?)
end
EOF
runs nogrant 0 ""

# Inside the grant, the run-time check admits the value.
cat > "$DIR/inside.blz" <<'EOF'
allow fs path("data/*")

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    println(File.exists(&a, "da".concat(&a, "ta/none.txt"))?)
end
EOF
runs inside 0 ""

exit "$fail"
