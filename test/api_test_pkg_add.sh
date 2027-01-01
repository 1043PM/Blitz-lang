#!/usr/bin/env bash
# End-to-end `blz add` / `blz remove` against a file:// registry: manifest
# mutation + re-resolve, compile-after-add, and lock cleanup after removing
# the last dependency.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
REPO="$(pwd)"
ENGINE="$REPO/blitz.sh"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_add_test.XXXXXX")
trap 'rm -rf "$DIR"' EXIT

fail() { echo "FAIL: $1"; exit 1; }

REG="$DIR/registry"
mk_pkg() {
    local name="$1" ver="$2"
    local src="$DIR/build-$name"
    mkdir -p "$src" "$REG/$name/$ver"
    printf '[package]\nname = "%s"\nversion = "%s"\nblitz = "0.13"\n' "$name" "$ver" > "$src/blitz.toml"
    cp "$src/blitz.toml" "$REG/$name/$ver/blitz.toml"
    printf 'pub fn %s_num() -> i64\n    return 40\nend\n' "$name" > "$src/$name.blz"
    tar -czf "$REG/$name/$ver/$name-$ver.tar.gz" -C "$src" .
}
mk_pkg greeter 1.0.0

PROJ="$DIR/proj"
mkdir -p "$PROJ/src"
cat > "$PROJ/blitz.toml" <<EOF
[package]
name = "app"
version = "0.1.0"
blitz = "0.13"

[registry]
mirrors = ["file://$REG"]
EOF

# ── 1. add without a version is refused (no 'latest' in v1) ──
OUT0=$( (cd "$PROJ" && "$ENGINE" add greeter 2>&1) || true )
grep -q "specify a version" <<< "$OUT0" || fail "add-without-version not refused (got: $OUT0)"

# ── 2. add greeter@1.0.0: mutate manifest, re-resolve, write lock ──
OUT1=$(cd "$PROJ" && "$ENGINE" add greeter@1.0.0 2>&1) || fail "add failed: $OUT1"
grep -q 'greeter = "1.0.0"' "$PROJ/blitz.toml" || fail "manifest not mutated"
[ -f "$PROJ/blitz.lock" ] || fail "lock not written after add"
grep -q '\[greeter\]' "$PROJ/blitz.lock" || fail "greeter missing from lock"
[ -f "$PROJ/.blitz/pkg/greeter-1.0.0/greeter.blz" ] || fail "greeter not installed after add"

# ── 3. compile against the freshly added package ──
cat > "$PROJ/src/main.blz" <<'EOF'
import "greeter/greeter.blz"

fn main()
    println(greeter_num())
end
EOF
(cd "$PROJ" && BLITZ_HOME="$REPO" "$BLITZC" src/main.blz out.c >/dev/null 2>&1) \
    || fail "compile after add failed"

# ── 4. adding a second registry dep leaves the first intact ──
mk_pkg shouter 2.0.0
OUT2=$(cd "$PROJ" && "$ENGINE" add shouter@2.0.0 2>&1) || fail "second add failed: $OUT2"
grep -q 'greeter = "1.0.0"' "$PROJ/blitz.toml" || fail "first dep lost on second add"
grep -q 'shouter = "2.0.0"' "$PROJ/blitz.toml" || fail "second dep not added"

# ── 5. remove of an absent dep errors, manifest untouched ──
OUT3=$( (cd "$PROJ" && "$ENGINE" remove nosuch 2>&1) || true )
grep -q "not a dependency" <<< "$OUT3" || fail "absent remove not reported (got: $OUT3)"
grep -q 'greeter = "1.0.0"' "$PROJ/blitz.toml" || fail "manifest changed on failed remove"

# ── 6. remove shouter: gone from manifest and lock, greeter stays ──
OUT4=$(cd "$PROJ" && "$ENGINE" remove shouter 2>&1) || fail "remove failed: $OUT4"
grep -q 'shouter' "$PROJ/blitz.toml" && fail "shouter still in manifest"
grep -q '\[shouter\]' "$PROJ/blitz.lock" && fail "shouter still in lock"
grep -q '\[greeter\]' "$PROJ/blitz.lock" || fail "greeter dropped from lock by mistake"

# ── 7. remove the last dep: lock is removed entirely ──
OUT5=$(cd "$PROJ" && "$ENGINE" remove greeter 2>&1) || fail "final remove failed: $OUT5"
grep -q 'greeter' "$PROJ/blitz.toml" && fail "greeter still in manifest"
[ -f "$PROJ/blitz.lock" ] && fail "lock should be gone with zero deps"

echo "PASS"
