#!/usr/bin/env bash
# A capability grant constrains every call whose callee's DECLARATION marks the
# parameter it fills — `@path(...)` / `@host(...)` — whatever the callee's name,
# whichever slot, in every call spelling.
#
# The grant used to be enforced for three hardcoded names (File_write, File_read,
# File_open) at a hardcoded argument index, and `host(...)` was parsed and then
# checked by nothing. Each case below compiled with no diagnostic before.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="$1"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_cap_grants.XXXXXX")
trap 'rm -rf "$DIR"' EXIT
fail=0

# expect_lines <file> <expected E003 count> <line:text>...
expect() {
    local file="$1" want="$2"
    shift 2
    local rc=0 out got spec line text
    out=$("$BLITZC" run "$file" "$DIR/out.c" 2>&1) || rc=$?
    got=$(grep -c "E003:" <<< "$out" || true)
    if [ "$rc" -eq 0 ] || [ "$got" -ne "$want" ]; then
        echo "FAIL: $(basename "$file"): expected $want E003 diagnostic(s), got $got (rc=$rc)"
        echo "$out"
        fail=1
        return
    fi
    for spec in "$@"; do
        line="${spec%%|*}"
        text="${spec#*|}"
        if ! grep -qF "$(basename "$file"):$line: $text" <<< "$out"; then
            echo "FAIL: $(basename "$file"): no '$text' at line $line"
            echo "$out"
            fail=1
        fi
    done
}

expect_clean() {
    local file="$1" rc=0 out
    out=$("$BLITZC" run "$file" "$DIR/out.c" 2>&1) || rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "FAIL: $(basename "$file") must compile:"
        echo "$out"
        fail=1
    fi
}

# --- Every std/ function that declares a path or host parameter -------------
cat > "$DIR/std_bad.blz" <<'EOF'
import "std/os.blz"
import "std/net.blz"

allow fs path("data/*"), net host("localhost")

const SECRET: string = "etc/passwd"

fn main()
    mut arena = Arena.new(1024)
    defer arena.destroy()
    File.remove("etc/hosts")?
    File.rename("data/a", "etc/b")?
    File.rename("etc/a", "data/b")?
    Dir.create("tmp/x")?
    println(File.exists(&arena, SECRET)?)
    Net.bind(3, "0.0.0.0", 80)?
    println(Path.canonical(&arena, "etc/z") ?? "")
    println(File.read(&arena, "etc/r").ok)
end
EOF
expect "$DIR/std_bad.blz" 8 \
    "11|E003: path 'etc/hosts' not allowed by the grants of" \
    "12|E003: path 'etc/b'" \
    "13|E003: path 'etc/a'" \
    "14|E003: path 'tmp/x'" \
    "15|E003: path 'etc/passwd'" \
    "16|E003: host '0.0.0.0' not allowed by the grants of" \
    "17|E003: path 'etc/z'" \
    "18|E003: path 'etc/r'"


# --- A user declaration, in the receiver form and the namespace form ---------
cat > "$DIR/user_bad.blz" <<'EOF'
allow fs path("data/*")

struct Store
    root: i64
end

@path(dst)
fn Store_save(s: *Store, dst: string, body: string) -> i64 performs fs
    return s.root + body.length
end

@path(p)
fn open_it(p: string) -> i64 performs fs
    return p.length
end

fn main()
    mut st = Store { root: 1 }
    println(st.save("out/x", "body"))
    println(Store_save(&st, "out/y", "body"))
    println(open_it("etc/z"))
    println(st.save("data/ok", "etc/not-a-path"))
end
EOF
expect "$DIR/user_bad.blz" 3 \
    "19|E003: path 'out/x'" \
    "20|E003: path 'out/y'" \
    "21|E003: path 'etc/z'"

# --- A user declaration marked @host --------------------------------------
cat > "$DIR/host_bad.blz" <<'EOF'
allow net host("localhost"), net host("*.internal")

@host(peer)
fn dial(peer: string, port: i64) -> i64 performs net
    return port + peer.length
end

fn main()
    println(dial("localhost", 1))
    println(dial("db.internal", 2))
    println(dial("0.0.0.0", 3))
end
EOF
expect "$DIR/host_bad.blz" 1 \
    "11|E003: host '0.0.0.0' not allowed by the grants of"

# --- Positive controls --------------------------------------------------------
cat > "$DIR/ok.blz" <<'EOF'
allow fs path("data/*"), net host("localhost")

const DATA: string = "data/cfg"

@path(p)
fn touch(p: string) -> i64 performs fs
    return p.length
end

@host(h)
fn reach(h: string) -> i64 performs net
    return h.length
end

fn dynamic(p: string) -> i64 performs fs
    return touch(p)
end

fn shadowed() -> i64 performs fs
    const DATA: string = "etc/runtime-value"
    return touch(DATA)
end

fn main()
    println(touch("data/a"))
    println(touch(DATA))
    println(dynamic("data/passed-on"))
    println(shadowed())
    println(reach("localhost"))
end
EOF
expect_clean "$DIR/ok.blz"

# A file with a host grant and no path grant constrains hosts only.
cat > "$DIR/kinds.blz" <<'EOF'
allow fs, net host("localhost")

@path(p)
fn touch(p: string) -> i64 performs fs
    return p.length
end

fn main()
    println(touch("etc/anything"))
end
EOF
expect_clean "$DIR/kinds.blz"

# std/ callees inside their grants, and a marked parameter passed on, compile.
cat > "$DIR/std_ok.blz" <<'EOF'
import "std/net.blz"

allow fs path("data/*"), net host("*.internal"), net host("localhost")

const DATA: string = "data/cfg"

fn dynamic(a: *Arena, p: string) -> Result<bool> performs fs
    return File.exists(a, p)
end

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    println(File.exists(&a, "data/a")?)
    println(File.exists(&a, DATA)?)
    println(dynamic(&a, "data/passed-on")?)
    const r1: Result<void> = Net.bind(3, "localhost", 80)
    const r2: Result<void> = Net.bind(3, "db.internal", 80)
    println(r1.ok or r2.ok)
end
EOF
expect_clean "$DIR/std_ok.blz"

# --- The annotation names a parameter, of type string ------------------------
cat > "$DIR/param_bad.blz" <<'EOF'
@path(nope)
fn f(p: string) -> i64
    return p.length
end

fn main()
    println(f("x"))
end
EOF
rc=0
out=$("$BLITZC" run "$DIR/param_bad.blz" "$DIR/out.c" 2>&1) || rc=$?
if [ "$rc" -eq 0 ] || ! grep -qF "E_GRANT_PARAM: \`@path(nope)\` names no parameter of 'f'" <<< "$out"; then
    echo "FAIL: @path naming no parameter is not E_GRANT_PARAM"; echo "$out"; fail=1
fi

cat > "$DIR/type_bad.blz" <<'EOF'
@host(port)
fn g(port: i64) -> i64
    return port
end

fn main()
    println(g(1))
end
EOF
rc=0
out=$("$BLITZC" run "$DIR/type_bad.blz" "$DIR/out.c" 2>&1) || rc=$?
if [ "$rc" -eq 0 ] || ! grep -qF "E_GRANT_PARAM: \`@host(port)\` marks a parameter that is not a \`string\`" <<< "$out"; then
    echo "FAIL: @host on an i64 parameter is not E_GRANT_PARAM"; echo "$out"; fail=1
fi

# --- Net.connect carries @host(host), like Net.bind ----------------------------
cat > "$DIR/connect_ok.blz" <<'EOF'
import "std/net.blz"

allow net host("127.0.0.1")

fn main()
    const r: Result<i64> = Net.connect("127.0.0.1", 1)
    println(r.ok)
end
EOF
expect_clean "$DIR/connect_ok.blz"

cat > "$DIR/connect_bad.blz" <<'EOF'
import "std/net.blz"

allow net host("127.0.0.1")

fn main()
    const r: Result<i64> = Net.connect("example.com", 80)
    println(r.ok)
end
EOF
expect "$DIR/connect_bad.blz" 1 \
    "6|E003: host 'example.com' not allowed by the grants of"

# Both diagnostics are about the annotation, and are known only after the
# function it marks has parsed. They are reported at the annotation's own line,
# and they are the only report: the declaration parsed fine, so nothing after it
# may be read as the remains of a mistake.
for f in param_bad type_bad; do
    out=$("$BLITZC" run "$DIR/$f.blz" "$DIR/out.c" 2>&1) || true
    if ! grep -qF "$f.blz:1: E_GRANT_PARAM" <<< "$out"; then
        echo "FAIL: $f's E_GRANT_PARAM is not reported at the annotation (line 1)"; echo "$out"; fail=1
    fi
    if [ "$(grep -c 'Error at' <<< "$out")" -ne 1 ]; then
        echo "FAIL: $f's E_GRANT_PARAM brought follow-on errors"; echo "$out"; fail=1
    fi
done

exit "$fail"
