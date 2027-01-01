#!/usr/bin/env bash
# End-to-end `blitz install` against a file:// registry.
# Covers: transitive resolve-fetch loop, sha256 TOFU + lock write, extraction
# into .blitz/pkg/, compile-after-install, tamper refusal (byte-pinned lock),
# path-traversal refusal, name-mismatch refusal, .gitignore append.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
REPO="$(pwd)"
ENGINE="$REPO/blitz.sh"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_install_test.XXXXXX")
trap 'rm -rf "$DIR"' EXIT

fail() { echo "FAIL: $1"; exit 1; }

REG="$DIR/registry"

# ── Build a tiny registry: greeter 1.0.0 depends on shouter 1.2.0 ──
mk_pkg() { # name version [dep_name dep_version]
    local name="$1" ver="$2" dep="${3:-}" depver="${4:-}"
    local src="$DIR/build-$name"
    mkdir -p "$src" "$REG/$name/$ver"
    {
        printf '[package]\nname = "%s"\nversion = "%s"\nblitz = "0.13"\n' "$name" "$ver"
        if [ -n "$dep" ]; then printf '\n[deps]\n%s = "%s"\n' "$dep" "$depver"; fi
    } > "$src/blitz.toml"
    cp "$src/blitz.toml" "$REG/$name/$ver/blitz.toml"
    cat > "$src/$name.blz" <<EOF
pub fn ${name}_num() -> i64
    return 40
end
EOF
    tar -czf "$REG/$name/$ver/$name-$ver.tar.gz" -C "$src" .
}
mk_pkg shouter 1.2.0
mk_pkg greeter 1.0.0 shouter 1.2.0

# ── Project depending only on greeter (shouter arrives transitively) ──
PROJ="$DIR/proj"
mkdir -p "$PROJ/src" "$PROJ/.git"
cat > "$PROJ/blitz.toml" <<EOF
[package]
name = "app"
version = "0.1.0"
blitz = "0.13"

[deps]
greeter = "1.0.0"

[registry]
mirrors = ["file://$REG"]
EOF

# ── 1. install resolves transitively, verifies, deploys, writes the lock ──
OUT1=$(cd "$PROJ" && "$ENGINE" install 2>&1) || fail "install failed: $OUT1"
grep -q "installed 2 package(s)" <<< "$OUT1" || fail "expected 2 packages (got: $OUT1)"
[ -f "$PROJ/.blitz/pkg/greeter-1.0.0/greeter.blz" ] || fail "greeter not deployed"
[ -f "$PROJ/.blitz/pkg/shouter-1.2.0/shouter.blz" ] || fail "transitive shouter not deployed"
[ -f "$PROJ/blitz.lock" ] || fail "blitz.lock not written"
WANT_SHA=$(sha256sum "$REG/greeter/1.0.0/greeter-1.0.0.tar.gz" | cut -d' ' -f1)
grep -q "$WANT_SHA" "$PROJ/blitz.lock" || fail "lock sha does not match the tarball"
grep -qx '.blitz/' "$PROJ/.gitignore" || fail ".gitignore not appended"

# ── 2. compile against the installed cache ──
cat > "$PROJ/src/main.blz" <<'EOF'
import "greeter/greeter.blz"

fn main()
    println(greeter_num())
end
EOF
(cd "$PROJ" && BLITZ_HOME="$REPO" "$BLITZC" src/main.blz out.c >/dev/null 2>&1) \
    || fail "compile against installed package failed"

# ── 3. re-install is idempotent (byte-pinned lock verifies clean) ──
OUT3=$(cd "$PROJ" && "$ENGINE" install 2>&1) || fail "re-install failed: $OUT3"

# ── 4. tamper refusal: registry serves different bytes for a locked version ──
printf '\n# tampered\n' >> "$DIR/build-greeter/greeter.blz"
tar -czf "$REG/greeter/1.0.0/greeter-1.0.0.tar.gz" -C "$DIR/build-greeter" .
OUT4=$( (cd "$PROJ" && "$ENGINE" install 2>&1) || true )
grep -q "sha256 mismatch" <<< "$OUT4" || fail "tampered tarball not refused (got: $OUT4)"
[ -f "$PROJ/.blitz/pkg/greeter-1.0.0/greeter.blz" ] || fail "refused install clobbered the existing cache"
# Recovery path: dropping the lock re-TOFUs against the new bytes.
rm -rf "$DIR/build-greeter"
mk_pkg greeter 1.0.0 shouter 1.2.0
OUT4B=$(cd "$PROJ" && rm -f blitz.lock && "$ENGINE" install 2>&1) || fail "recovery install failed: $OUT4B"

# ── 5. path traversal refusal ──
# Craft a tarball whose member name starts with ../ (GNU tar --transform;
# GNU tar is the platform contract — Linux, macOS via gtar in CI, git-bash).
mkdir -p "$REG/evil/0.1.0"
printf '[package]\nname = "evil"\nversion = "0.1.0"\nblitz = "0.13"\n' > "$REG/evil/0.1.0/blitz.toml"
echo "boom" > "$DIR/escape.txt"
tar -czf "$REG/evil/0.1.0/evil-0.1.0.tar.gz" --transform 's|^|../|' -C "$DIR" escape.txt
grep -qE '(^|/)\.\.(/|$)' < <(tar -tzf "$REG/evil/0.1.0/evil-0.1.0.tar.gz") || fail "could not craft traversal tarball"
cat > "$PROJ/blitz.toml" <<EOF
[package]
name = "app"
version = "0.1.0"
blitz = "0.13"

[deps]
evil = "0.1.0"

[registry]
mirrors = ["file://$REG"]
EOF
OUT5=$( (cd "$PROJ" && rm -f blitz.lock && "$ENGINE" install 2>&1) || true )
grep -q "unsafe path" <<< "$OUT5" || fail "traversal tarball not refused (got: $OUT5)"

# ── 6. name-mismatch refusal: tarball declares a different internal name ──
mkdir -p "$REG/wolf/1.0.0"
cp "$REG/shouter/1.2.0/blitz.toml" "$DIR/wolf-manifest.toml" 2>/dev/null || true
mkdir -p "$DIR/build-wolf"
printf '[package]\nname = "sheep"\nversion = "1.0.0"\nblitz = "0.13"\n' > "$DIR/build-wolf/blitz.toml"
printf '[package]\nname = "wolf"\nversion = "1.0.0"\nblitz = "0.13"\n' > "$REG/wolf/1.0.0/blitz.toml"
tar -czf "$REG/wolf/1.0.0/wolf-1.0.0.tar.gz" -C "$DIR/build-wolf" .
cat > "$PROJ/blitz.toml" <<EOF
[package]
name = "app"
version = "0.1.0"
blitz = "0.13"

[deps]
wolf = "1.0.0"

[registry]
mirrors = ["file://$REG"]
EOF
OUT6=$( (cd "$PROJ" && rm -f blitz.lock && "$ENGINE" install 2>&1) || true )
grep -q "contains package 'sheep'" <<< "$OUT6" || fail "name-mismatch tarball not refused (got: $OUT6)"

# ── 7. .gitignore lacking a trailing newline must not fuse onto its last line ──
GI="$DIR/gitproj"
mkdir -p "$GI/.git"
cat > "$GI/blitz.toml" <<EOF
[package]
name = "app"
version = "0.1.0"
blitz = "0.13"

[deps]
greeter = "1.0.0"

[registry]
mirrors = ["file://$REG"]
EOF
printf 'node_modules' > "$GI/.gitignore"   # no trailing newline
(cd "$GI" && "$ENGINE" install >/dev/null 2>&1) || fail "install into no-newline-gitignore project failed"
grep -qx 'node_modules' "$GI/.gitignore" || fail ".gitignore existing rule was corrupted"
grep -qx '\.blitz/' "$GI/.gitignore" || fail ".blitz/ not on its own line"

echo "PASS"
