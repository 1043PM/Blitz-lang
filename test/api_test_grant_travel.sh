#!/usr/bin/env bash
# A capability grant travels with the call.
#
# A value reaching a parameter marked `@path` / `@host` must satisfy every grant
# of that kind on the call path — each granted file whose code is on the stack
# constrains what is done on its behalf — so a function in a file with no grant,
# or with a wider one, cannot do for a granted caller what that caller's grant
# refuses. The leaf that takes the value judges it against that chain before its
# system call (R73 §3.5), and a refusal is an Error that names the grant
# and the file it belongs to (§3.4) — the call never reaches the kernel. Every
# one of them deleted its file under the compiler before grants travelled.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
ROOT="$(pwd)"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_grant_travel.XXXXXX")
trap 'rm -rf "$DIR"' EXIT
. "$ROOT/tools/cflags.sh"
fail=0
mkdir -p "$DIR/lib" "$DIR/secret" "$DIR/data"

# runs <name> <want-exit> <stderr text or ""> — compile, link, run in $DIR with
# a fresh secret/k2, which must survive a refusal (a run that expects one).
runs() {
    local rc=0 out
    : > "$DIR/secret/k2"
    out=$(cd "$DIR" && "$BLITZC" run "$1.blz" "$1.c" 2>&1) || rc=$?
    if [ "$rc" -ne 0 ]; then echo "FAIL: $1 must compile:"; echo "$out"; fail=1; return; fi
    if ! gcc $BLZ_CSEM -I "$ROOT/lib" "$DIR/$1.c" -o "$DIR/$1" -lm -w -lpthread; then
        echo "FAIL: $1 must link"; fail=1; return
    fi
    rc=0
    (cd "$DIR" && "./$1" > "$1.out" 2> "$1.run") || rc=$?
    if [ "$rc" -ne "$2" ] || { [ -n "$3" ] && ! grep -qF "$3" "$DIR/$1.run"; }; then
        echo "FAIL: $1: want exit $2 and '$3', got exit $rc:"; cat "$DIR/$1.run"; fail=1
    fi
    if [ -n "$3" ] && [ ! -e "$DIR/secret/k2" ]; then echo "FAIL: $1: secret/k2 was removed"; fail=1; fi
}

cat > "$DIR/lib/helpers.blz" <<'EOF'
// No grant here: this file constrains nothing, and loosens nothing.
pub fn wipe_derived(arena: *Arena, t: string) -> Result<void, FsError> performs fs
    File.remove(t.concat(arena, ""))?
    return Ok()
end

pub fn relay(arena: *Arena, n: i64) -> Result<void, FsError> performs fs
    return wipe_derived(arena, "secret/k".concat(arena, String.fromInt(arena, n)))
end

pub fn each(n: i64, body: fn(i64) -> bool) -> bool
    return body(n)
end

pub fn wipe_via(arena: *Arena, t: string) -> bool performs fs
    return each(2, fn(n: i64) -> bool
        const r: Result<void> = File.remove(t.concat(arena, ""))
        if r.ok == false eprintln(r.error) end
        return r.ok
    end)
end

pub fn sweep(n: i64) -> Result<void, FsError> performs fs
    mut a = Arena.new(1024)
    defer a.destroy()
    const r: Result<void> = File.remove("secret/k".concat(&a, String.fromInt(&a, n)))
    if r.ok == false eprintln(r.error) end
    return Ok()
end
EOF

# A function in a grantless file derives the path from what it was handed.
cat > "$DIR/derived.blz" <<'EOF'
import "lib/helpers.blz"

allow fs path("data/*")

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    wipe_derived(&a, "secret/k2")?
end
EOF
runs derived 1 "remove 'secret/k2': outside this program's grant (allow fs path(\"data/*\") in derived.blz)"

# A callee whose own file grants MORE does not loosen its caller's grant: its
# literal passes its own grant at compile time, and the caller's at run time
# refuses it.
cat > "$DIR/lib/wide.blz" <<'EOF'
allow fs path("secret/*")

pub fn wipe_k2() -> Result<void, FsError> performs fs
    File.remove("secret/k2")?
    return Ok()
end
EOF
cat > "$DIR/wider.blz" <<'EOF'
import "lib/wide.blz"

allow fs path("data/*")

fn main()
    wipe_k2()?
end
EOF
runs wider 1 "remove 'secret/k2': outside this program's grant (allow fs path(\"data/*\") in wider.blz)"

# Three files: the grant of the first holds two calls away.
cat > "$DIR/chain.blz" <<'EOF'
import "lib/helpers.blz"

allow fs path("data/*")

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    relay(&a, 2)?
end
EOF
runs chain 1 "remove 'secret/k2': outside this program's grant (allow fs path(\"data/*\") in chain.blz)"

# A closure written in a grantless file and called back by a grantless function
# runs on behalf of the granted caller below them both.
cat > "$DIR/closure.blz" <<'EOF'
import "lib/helpers.blz"

allow fs path("data/*")

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    println(wipe_via(&a, "secret/k2"))
end
EOF
runs closure 0 "remove 'secret/k2': outside this program's grant (allow fs path(\"data/*\") in closure.blz)"

# A spawned task carries its creator's grants, though it outlives the frame.
cat > "$DIR/spawned.blz" <<'EOF'
import "lib/helpers.blz"

allow sync, fs path("data/*")

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    spawn(a) sweep(2)
end
EOF
runs spawned 0 "remove 'secret/k2': outside this program's grant (allow fs path(\"data/*\") in spawned.blz)"

# A host derived in a grantless file is held to the caller's host grant.
cat > "$DIR/lib/net_helpers.blz" <<'EOF'
import "std/net.blz"

pub fn open_any(arena: *Arena) -> Result<void, NetError> performs net
    Net.bind(3, "0.0.0".concat(arena, ".0"), 80)?
    return Ok()
end
EOF
cat > "$DIR/host.blz" <<'EOF'
import "lib/net_helpers.blz"

allow net host("localhost")

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    open_any(&a)?
end
EOF
runs host 1 "bind '0.0.0.0': outside this program's grant (allow net host(\"localhost\") in host.blz)"

# The refusal names every grant of the refusing file, however many it declares.
{
    echo 'import "lib/helpers.blz"'
    for i in $(seq 1 40); do echo "allow fs path(\"data/a_rather_long_directory_name_$i/*\")"; done
    printf '\nfn main()\n    mut a = Arena.new(1024)\n    defer a.destroy()\n    wipe_derived(&a, "secret/k2")?\nend\n'
} > "$DIR/many.blz"
runs many 1 "path(\"data/a_rather_long_directory_name_40/*\") in many.blz)"

# Inside every grant on the path, the call proceeds.
cat > "$DIR/inside.blz" <<'EOF'
import "lib/helpers.blz"

allow fs path("data/*")

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    const r: Result<void> = wipe_derived(&a, "data/none")
    println(r.ok)
end
EOF
runs inside 0 ""

# A program with no grant anywhere carries no grant machinery at all. It only
# reads: one that writes must declare where (R73 D1, E_GRANT_REQUIRED).
cat > "$DIR/plain.blz" <<'EOF'
fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    const r: Result<string> = File.read(&a, "data/none")
    println(r.ok)
end
EOF
runs plain 0 ""
if grep -q "__blitz_grant" "$DIR/plain.c"; then echo "FAIL: plain: grant machinery emitted with no grant"; fail=1; fi

exit "$fail"
