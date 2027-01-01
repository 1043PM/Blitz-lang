#!/usr/bin/env bash
# `blitz doc`'s **Shape.** line describes the documented FILE. Every program
# carries the prelude, and the contract and machine counts were taken over the
# whole compilation unit, so a file that wrote one `ensure` was credited with
# std/vec's and std/hashmap's clauses too — while the declaration count on the
# same line was already the file's own.
# EVIDENCE(tour-doc): `blz doc` prints a Markdown document of the file's certificate
# EVIDENCE(tour-doc-regen): each run prints the document from the source it is given
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="${1:-$REPO/build/blitzc}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

cat > "$TMP/helper.blz" <<'EOF'
pub fn clamp_pos(n: i64) -> Result<i64>
    require n > -1000
    ensure result >= 0
    if n < 0 return Ok(0) end
    return Ok(n)
end

pub machine Relay
    state Open
    state Off terminal
    on stop: Open -> Off
end
EOF

cat > "$TMP/shape.blz" <<'EOF'
import "helper.blz"

fn halve(n: i64) -> Result<i64>
    ensure result <= n
    return Ok(n / 2)
end

fn main()
    mut r = Relay { state: Relay.Open }
    r.stop()?
    println(halve(clamp_pos(8) ?? 0) ?? 0)
end
EOF

OUT=$(cd "$TMP" && BLITZ_HOME="$REPO" "$BLITZC" doc "$TMP/shape.blz" 2>/dev/null) || fail "blitz doc failed"
SHAPE=$(printf '%s\n' "$OUT" | grep '^\*\*Shape\.\*\*')
grep -q '^\*\*Shape\.\*\* 1 contract clauses (' <<< "$SHAPE" \
    || fail "the file writes one clause; the prelude's and helper.blz's are not its own: [$SHAPE]"
grep -q '· 0 state machines ·' <<< "$SHAPE" \
    || fail "the file declares no machine; helper.blz's Relay is not its own: [$SHAPE]"
grep -q '0 of 2 declarations public' <<< "$SHAPE" \
    || fail "the declaration count is the file's: [$SHAPE]"

# The same file's view from helper.blz counts helper's own two clauses and one machine.
HOUT=$(cd "$TMP" && BLITZ_HOME="$REPO" "$BLITZC" doc "$TMP/helper.blz" 2>/dev/null) || fail "blitz doc helper failed"
HSHAPE=$(printf '%s\n' "$HOUT" | grep '^\*\*Shape\.\*\*')
grep -q '^\*\*Shape\.\*\* 2 contract clauses (' <<< "$HSHAPE" || fail "helper.blz writes two clauses: [$HSHAPE]"
grep -q '· 1 state machines ·' <<< "$HSHAPE" || fail "helper.blz declares one machine: [$HSHAPE]"
exit 0
