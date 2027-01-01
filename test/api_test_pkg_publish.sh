#!/usr/bin/env bash
# End-to-end signed publish: keygen → publish (sign) → install verifies the
# tarball against the signed transparency log; name-takeover, tamper, and
# [deps.paths] publishes are refused.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
REPO="$(pwd)"
ENGINE="$REPO/blitz.sh"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_publish_test.XXXXXX")
trap 'rm -rf "$DIR"' EXIT

fail() { echo "FAIL: $1"; exit 1; }

REG="$DIR/registry"
mkdir -p "$REG"
export BLITZ_KEYDIR="$DIR/keys"          # isolate from the real ~/.blitz

# ── 1. keygen creates a 0600 seed + prints a 64-hex public key ──
KOUT=$("$ENGINE" keygen alice 2>&1) || fail "keygen failed: $KOUT"
[ -f "$DIR/keys/alice.seed" ] || fail "seed not written"
SEEDLEN=$(tr -d '\n' < "$DIR/keys/alice.seed" | wc -c)
[ "$SEEDLEN" -eq 64 ] || fail "seed is not 64 hex chars (got $SEEDLEN)"
grep -qE 'public key: [0-9a-f]{64}' <<< "$KOUT" || fail "keygen didn't print a 64-hex pubkey"

# ── 2. publish a package (signed) ──
PKG="$DIR/greeter"
mkdir -p "$PKG"
cat > "$PKG/blitz.toml" <<'EOF'
[package]
name = "greeter"
version = "1.0.0"
blitz = "0.13"
EOF
cat > "$PKG/greeter.blz" <<'EOF'
pub fn greeter_num() -> i64
    return 42
end
EOF
POUT=$(cd "$PKG" && "$ENGINE" publish "$REG" alice 2>&1) || fail "publish failed: $POUT"
[ -f "$REG/greeter/1.0.0/greeter-1.0.0.tar.gz" ] || fail "tarball not placed"
[ -f "$REG/keys/greeter.pub" ] || fail "author key not TOFU-stored"
VOUT=$("$BLITZC" pkg log-verify "$REG/log.txt") && grep -q "ok" <<< "$VOUT" || fail "log doesn't verify after publish: $VOUT"
# the log fingerprint must not be the placeholder '-'
grep -q $'\t-\t' "$REG/log.txt" && fail "log still has placeholder fingerprint"

# ── 3. install from the signed registry verifies against the log ──
PROJ="$DIR/proj"; mkdir -p "$PROJ/src"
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
(cd "$PROJ" && "$ENGINE" install >/dev/null 2>&1) || fail "install from signed registry failed"
[ -f "$PROJ/.blitz/pkg/greeter-1.0.0/greeter.blz" ] || fail "greeter not installed"

# ── 4. name-takeover: a DIFFERENT key cannot publish an existing name ──
"$ENGINE" keygen mallory >/dev/null 2>&1 || fail "second keygen failed"
PKG2="$DIR/greeter2"; mkdir -p "$PKG2"
cat > "$PKG2/blitz.toml" <<'EOF'
[package]
name = "greeter"
version = "2.0.0"
blitz = "0.13"
EOF
printf 'pub fn greeter_num() -> i64\n    return 666\nend\n' > "$PKG2/greeter.blz"
TOUT=$( (cd "$PKG2" && "$ENGINE" publish "$REG" mallory 2>&1) || true )
grep -qi "different key\|owned by" <<< "$TOUT" || fail "name-takeover not refused (got: $TOUT)"

# ── 5. re-publishing the SAME version is refused (immutable) ──
ROUT=$( (cd "$PKG" && "$ENGINE" publish "$REG" alice 2>&1) || true )
grep -qi "already in the transparency log" <<< "$ROUT" || fail "duplicate version publish not refused (got: $ROUT)"

# ── 6. a [deps.paths] package cannot be published ──
PKG3="$DIR/withpath"; mkdir -p "$PKG3"
cat > "$PKG3/blitz.toml" <<'EOF'
[package]
name = "withpath"
version = "1.0.0"
blitz = "0.13"

[deps.paths]
localthing = "../localthing"
EOF
printf 'pub fn wp() -> i64\n    return 1\nend\n' > "$PKG3/withpath.blz"
DOUT=$( (cd "$PKG3" && "$ENGINE" publish "$REG" alice 2>&1) || true )
grep -qi "deps.paths" <<< "$DOUT" || fail "[deps.paths] publish not refused (got: $DOUT)"

# ── 7. a signature over the wrong bytes fails verification (direct check) ──
REG3="$DIR/reg3"; mkdir -p "$REG3/keys"
GPUB=$(cat "$REG/keys/greeter.pub")
GSIG=$("$BLITZC" pkg sign-file "$DIR/keys/alice.seed" "greeter|1.0.0|realsha" | sed -n 's/^sig\t//p')
WOUT=$("$BLITZC" pkg publish-verify "$REG3" greeter 1.0.0 "wrongsha" "$GSIG" "$GPUB" 2>&1 || true)
grep -qi "does not verify" <<< "$WOUT" || fail "wrong-bytes signature accepted (got: $WOUT)"

echo "PASS"
