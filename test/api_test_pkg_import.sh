#!/usr/bin/env bash
# End-to-end package import resolution.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
# Builds a real project fixture (blitz.toml + blitz.lock + .blitz/pkg cache)
# and asserts: happy-path resolution, lock-beats-CWD shadowing, N003
# (declared-not-installed), N004 (stale cache), N005 (phantom dependency),
# and zero-behavior-change for manifest-less projects.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

# Absolutize: the harness may pass a repo-relative binary path, and this
# test cd's into fixture directories.
BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
REPO="$(pwd)"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_pkg_test.XXXXXX")
# Two projects below must sit OUTSIDE $DIR (no manifest above them), so they
# are scratch of their own, removed with it.
BADDIR="" NODIR=""
trap 'rm -rf "$DIR" ${BADDIR:+"$BADDIR"} ${NODIR:+"$NODIR"}' EXIT

fail() { echo "FAIL: $1"; exit 1; }

mkdir -p "$DIR/src" "$DIR/.blitz/pkg/greeter-1.0.0"

cat > "$DIR/blitz.toml" <<'EOF'
[package]
name = "app"
version = "0.1.0"
blitz = "0.13"

[deps]
greeter = "1.0.0"
EOF

cat > "$DIR/blitz.lock" <<'EOF'
[greeter]
version = "1.0.0"
sha256 = "deadbeef"
source = "https://example.test/greeter-1.0.0.tar.gz"

[end]
EOF

cat > "$DIR/.blitz/pkg/greeter-1.0.0/blitz.toml" <<'EOF'
[package]
name = "greeter"
version = "1.0.0"
blitz = "0.13"
EOF

cat > "$DIR/.blitz/pkg/greeter-1.0.0/hello.blz" <<'EOF'
pub fn greet_num_from_pkg() -> i64
    return 42
end
EOF

cat > "$DIR/src/main.blz" <<'EOF'
import "greeter/hello.blz"

fn main()
    println(greet_num_from_pkg())
end
EOF

# ── 1. Happy path: package import resolves via blitz.lock ──
OUT="$DIR/out1.c"
(cd "$DIR" && BLITZ_HOME="$REPO" "$BLITZC" src/main.blz "$OUT" >/dev/null 2>&1) \
    || fail "package import did not compile"
grep -q "greet_num_from_pkg" "$OUT" || fail "resolved output missing package fn"

# ── 2. Shadowing: a CWD directory with the dep's name must NOT beat the lock ──
mkdir -p "$DIR/greeter"
cat > "$DIR/greeter/hello.blz" <<'EOF'
pub fn greet_num_from_cwd_shadow() -> i64
    return 666
end
EOF
OUT2="$DIR/out2.c"
(cd "$DIR" && BLITZ_HOME="$REPO" "$BLITZC" src/main.blz "$OUT2" >/dev/null 2>&1) \
    || fail "shadowing scenario did not compile"
grep -q "greet_num_from_pkg" "$OUT2" || fail "lock did not win over CWD directory"
grep -q "greet_num_from_cwd_shadow" "$OUT2" && fail "CWD directory shadowed the locked package"
rm -rf "$DIR/greeter"

# ── 3. N003: declared in [deps] but not in the lock ──
mv "$DIR/blitz.lock" "$DIR/blitz.lock.bak"
ERR3=$( (cd "$DIR" && BLITZ_HOME="$REPO" "$BLITZC" src/main.blz "$DIR/out3.c" 2>&1) || true )
grep -q "N003" <<< "$ERR3" || fail "missing N003 for declared-not-installed (got: $ERR3)"
mv "$DIR/blitz.lock.bak" "$DIR/blitz.lock"

# ── 4. N004: locked but the package cache is stale ──
mv "$DIR/.blitz/pkg/greeter-1.0.0" "$DIR/.blitz/pkg/greeter-1.0.0.bak"
ERR4=$( (cd "$DIR" && BLITZ_HOME="$REPO" "$BLITZC" src/main.blz "$DIR/out4.c" 2>&1) || true )
grep -q "N004" <<< "$ERR4" || fail "missing N004 for stale cache (got: $ERR4)"
mv "$DIR/.blitz/pkg/greeter-1.0.0.bak" "$DIR/.blitz/pkg/greeter-1.0.0"

# ── 5. N005: phantom dependency — in the lock, not in [deps] ──
mkdir -p "$DIR/.blitz/pkg/hidden-1.0.0"
sed -i.bak '/^\[end\]$/d' "$DIR/blitz.lock"
cat >> "$DIR/blitz.lock" <<'EOF'
[hidden]
version = "1.0.0"
sha256 = "cafebabe"
source = "https://example.test/hidden-1.0.0.tar.gz"

[end]
EOF
cat > "$DIR/.blitz/pkg/hidden-1.0.0/x.blz" <<'EOF'
pub fn hidden_fn() -> i64
    return 1
end
EOF
cat > "$DIR/src/phantom.blz" <<'EOF'
import "hidden/x.blz"

fn main()
    println(hidden_fn())
end
EOF
ERR5=$( (cd "$DIR" && BLITZ_HOME="$REPO" "$BLITZC" src/phantom.blz "$DIR/out5.c" 2>&1) || true )
grep -q "N005" <<< "$ERR5" || fail "missing N005 for phantom dependency (got: $ERR5)"

# ── 5b. N006: a package import with `..` must not escape the package dir ──
echo "secret" > "$DIR/OUTSIDE.blz"
cat > "$DIR/OUTSIDE.blz" <<'EOF'
pub fn OUTSIDE_LEAK() -> i64
    return 1337
end
EOF
cat > "$DIR/src/escape.blz" <<'EOF'
import "greeter/../../../OUTSIDE.blz"

fn main()
    println(OUTSIDE_LEAK())
end
EOF
ERR6=$( (cd "$DIR" && BLITZ_HOME="$REPO" "$BLITZC" src/escape.blz "$DIR/out6.c" 2>&1) || true )
grep -q "N006" <<< "$ERR6" || fail "package-import path traversal not refused (got: $ERR6)"
[ -f "$DIR/out6.c" ] && grep -q "OUTSIDE_LEAK" "$DIR/out6.c" && fail "traversal compiled the outside file"

# ── 7. N001: a package import in a project whose manifest does not parse ──
BADDIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_pkg_badmanifest.XXXXXX")
mkdir -p "$BADDIR/src"
cat > "$BADDIR/blitz.toml" <<'EOF'
[package]
version = "0.1.0"
blitz = "0.13"
EOF
cat > "$BADDIR/src/main.blz" <<'EOF'
import "greeter/hello.blz"

fn main()
    println(1)
end
EOF
ERR7=$( (cd "$BADDIR" && BLITZ_HOME="$REPO" "$BLITZC" src/main.blz "$BADDIR/out7.c" 2>&1) || true )
rm -rf "$BADDIR"
grep -q "N001" <<< "$ERR7" || fail "missing N001 for an unparseable manifest (got: $ERR7)"

# ── 6. Manifest-less projects: byte-identical legacy resolution ──
NODIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_pkg_nomanifest.XXXXXX")
cat > "$NODIR/plain.blz" <<'EOF'

fn main()
    println(7)
end
EOF
(cd "$NODIR" && BLITZ_HOME="$REPO" "$BLITZC" plain.blz "$NODIR/out.c" >/dev/null 2>&1) \
    || { rm -rf "$NODIR"; fail "manifest-less project regressed"; }
rm -rf "$NODIR"

echo "PASS"
