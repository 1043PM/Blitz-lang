#!/usr/bin/env bash
# `--target=wasm32-wasip1` rejects, before anything is built, a program whose
# entry point reaches an effect the target lacks — and only such a program.
#
# The target lacks `net`, `sync` and `proc` (Target_lacks, src/effect_kinds.blz).
# Each one is reached here through a function in between, so the diagnostic has
# to follow the chain past the first call; the same programs compile natively,
# so the rejection is the target's and not the program's. The launcher's own
# refusals are pinned too: an unknown target, `blz test` with a target, and a
# missing toolchain. None of this needs a WASI toolchain — every case stops
# before the backend — so it runs on any machine; building and running a module
# is tools/lint_wasm_target.sh's.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_target.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

cat > net.blz <<'EOF'
import "std/net.blz"

fn serve(port: i64) -> Result<i64> performs net
    const s: i64 = Net.socket()?
    Net.bind(s, "127.0.0.1", port)?
    return Ok(s)
end

fn main()
    const r = serve(8080)
    println(r.ok)
end
EOF
cat > proc.blz <<'EOF'
import "std/process.blz"

allow proc exec("/usr/bin/ls")

@exec(program)
fn started(arena: *Arena, program: string) -> Result<ProcessExit>
    mut c: Command = Command.new(arena, program)
    return (c.start(arena)?).wait()
end

fn main()
    mut arena = Arena.new(1024)
    defer arena.destroy()
    println(started(&arena, "/usr/bin/ls").ok)
end
EOF
cat > sync.blz <<'EOF'
fn tick(n: i64) performs sync
    println(n)
end

fn main()
    mut arena = Arena.new(1024)
    defer arena.destroy()
    spawn(&arena) tick(3)
end
EOF
cat > plain.blz <<'EOF'
fn main()
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const r = File.read(&arena, "missing.txt")
    println(r.ok)
end
EOF
cat > lib_net.blz <<'EOF'
import "std/net.blz"

fn unused_server() -> Result<i64> performs net
    return Net.socket()
end

fn main()
    println(1)
end
EOF

cat > named_after.blz <<'EOF'
generic fn load<A, B>(a: A, b: B) -> i64 performs net
    return 1
end

fn load_config(n: i64) -> i64
    return n
end

fn main()
    println(load_config(1))
end
EOF

# expect_target <file> <effect> <chain>: rejected for the target with
# E_TARGET_EFFECT naming <effect> and the chain, nothing written; accepted natively.
expect_target() {
    local f="$1" eff="$2" chain="$3" out rc
    out=$("$BLITZC" "$f" "${f%.blz}.c" --target=wasm32-wasip1 2>&1); rc=$?
    [ $rc -ne 0 ] || fail "$f built for wasm32-wasip1, but its main reaches '$eff'" "$out"
    grep -qF "E_TARGET_EFFECT: main performs '$eff', which the wasm32-wasip1 target does not provide: $chain" <<< "$out" \
        || fail "$f: the diagnostic does not name '$eff' and the chain '$chain'" "$out"
    [ ! -e "${f%.blz}.c" ] || fail "$f: rejected, but C was written"
    out=$("$BLITZC" "$f" "${f%.blz}.native.c" 2>&1) || fail "$f does not compile natively, so the target is not what rejected it" "$out"
}
expect_target net.blz  net  "main → serve → Net_socket"
expect_target proc.blz proc "main → started → Process_wait"
expect_target sync.blz sync "main → blitz_spawn"

# A program that performs only what the target provides is accepted, and so is
# one that DECLARES a net function nothing the target runs reaches, a template that a
# function it does run is named after included (#2080).
for f in plain.blz lib_net.blz named_after.blz; do
    out=$("$BLITZC" "$f" "${f%.blz}.c" --target=wasm32-wasip1 2>&1) \
        || fail "$f is rejected for wasm32-wasip1, but its main reaches no effect the target lacks" "$out"
done

# An unknown target, a near spelling included, names the ones that exist.
out=$("$BLITZC" plain.blz x.c --target=wasm32-wasi 2>&1) && fail "--target=wasm32-wasi was accepted"
grep -qF "E_FLAG_VALUE: --target=<triple> takes one of wasm32-wasip1, not 'wasm32-wasi'" <<< "$out" \
    || fail "an unknown target does not list the ones that exist" "$out"

# The launcher: `blz test` builds natively, and a missing toolchain is named.
out=$("$REPO/blitz.sh" test plain.blz --target=wasm32-wasip1 2>&1) && fail "blz test --target was accepted"
grep -qF "E_TARGET_TEST:" <<< "$out" || fail "blz test --target is not E_TARGET_TEST" "$out"
out=$(WASI_SYSROOT="$TMP/no-sysroot" "$REPO/blitz.sh" run plain.blz --target=wasm32-wasip1 2>&1) \
    && fail "a run with no WASI sysroot succeeded"
grep -qF "E_TARGET_TOOLCHAIN:" <<< "$out" || fail "a missing WASI sysroot is not E_TARGET_TOOLCHAIN" "$out"

echo "PASS: api_test_target"
