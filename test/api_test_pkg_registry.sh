#!/usr/bin/env bash
# End-to-end registry reference impl: `blz registry-add` builds a static
# registry (layout + transparency log), `blz install` verifies the fetched
# tarball against the mirror's log, and log tampering is detected.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
REPO="$(pwd)"
ENGINE="$REPO/blitz.sh"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_registry_test.XXXXXX")
trap 'rm -rf "$DIR"' EXIT

fail() { echo "FAIL: $1"; exit 1; }

REG="$DIR/registry"
mkdir -p "$REG"

mk_tarball() {
    local name="$1" ver="$2"
    local src="$DIR/build-$name"
    mkdir -p "$src"
    printf '[package]\nname = "%s"\nversion = "%s"\nblitz = "0.13"\n' "$name" "$ver" > "$src/blitz.toml"
    printf 'pub fn %s_num() -> i64\n    return 40\nend\n' "$name" > "$src/$name.blz"
    tar -czf "$DIR/$name-$ver.tar.gz" -C "$src" .
}

# ── 1. registry-add populates the layout + writes the log ──
mk_tarball greeter 1.0.0
OUT1=$(cd "$DIR" && "$ENGINE" registry-add "$REG" "greeter-1.0.0.tar.gz" 2>&1) || fail "registry-add failed: $OUT1"
[ -f "$REG/greeter/1.0.0/greeter-1.0.0.tar.gz" ] || fail "tarball not placed"
[ -f "$REG/greeter/1.0.0/blitz.toml" ] || fail "manifest not placed"
[ -f "$REG/log.txt" ] || fail "log.txt not written"

# ── 2. a second add chains onto the log ──
mk_tarball shouter 2.0.0
(cd "$DIR" && "$ENGINE" registry-add "$REG" "shouter-2.0.0.tar.gz" >/dev/null 2>&1) || fail "second registry-add failed"
VOUT=$("$BLITZC" pkg log-verify "$REG/log.txt") || fail "log-verify failed: $VOUT"
grep -q "ok	2" <<< "$VOUT" || fail "expected 2 verified entries (got: $VOUT)"

# ── 3. install from the registry runs the log-consistency check ──
PROJ="$DIR/proj"
mkdir -p "$PROJ/src"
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
OUT3=$(cd "$PROJ" && "$ENGINE" install 2>&1) || fail "install (with log check) failed: $OUT3"
[ -f "$PROJ/.blitz/pkg/greeter-1.0.0/greeter.blz" ] || fail "greeter not installed"

# ── 4. tamper the log's recorded sha → install refuses ──
cp "$REG/log.txt" "$REG/log.txt.bak"
# Corrupt the greeter sha field (3rd column of its line) to a wrong 64-hex value.
awk -F'\t' 'BEGIN{OFS="\t"} $1=="greeter"{$3="0000000000000000000000000000000000000000000000000000000000000000"} {print}' \
    "$REG/log.txt.bak" > "$REG/log.txt"
rm -f "$PROJ/blitz.lock"; rm -rf "$PROJ/.blitz"
OUT4=$( (cd "$PROJ" && "$ENGINE" install 2>&1) || true )
# Either the chain breaks (verify) or the sha disagrees — both are refusals.
grep -qiE "log|sha256|refus|rewritten" <<< "$OUT4" || fail "tampered log not refused (got: $OUT4)"
mv "$REG/log.txt.bak" "$REG/log.txt"

# ── 4b. case-folded reserved-toplevel: STD/ is refused like std/ ──
CASE="$DIR/casepkg"
mkdir -p "$CASE/STD"
printf '[package]\nname = "casepkg"\nversion = "1.0.0"\nblitz = "0.13"\n' > "$CASE/blitz.toml"
COUT=$("$BLITZC" pkg check-layout casepkg 1.0.0 "$CASE" 2>&1 || true)
grep -qi "reserved top-level" <<< "$COUT" || fail "case-folded reserved dir 'STD/' not refused (got: $COUT)"

# ── 5. a mirror without log.txt still installs (TOFU, documented) ──
REG2="$DIR/registry-nolog"
mkdir -p "$REG2/greeter/1.0.0"
cp "$REG/greeter/1.0.0/"* "$REG2/greeter/1.0.0/"
cat > "$PROJ/blitz.toml" <<EOF
[package]
name = "app"
version = "0.1.0"
blitz = "0.13"

[deps]
greeter = "1.0.0"

[registry]
mirrors = ["file://$REG2"]
EOF
rm -f "$PROJ/blitz.lock"; rm -rf "$PROJ/.blitz"
OUT5=$(cd "$PROJ" && "$ENGINE" install 2>&1) || fail "install from log-less mirror failed: $OUT5"

echo "PASS"
