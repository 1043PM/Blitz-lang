#!/usr/bin/env bash
# `blitz doc` states each function's effects under a banner that says every
# claim is machine-checked. An `allocs` function allocates into its caller's
# ambient arena — its signature says so — yet it was badged "pure — no effect
# in it or in anything it calls". And the banner itself named `println` twice
# where it meant the print family.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="${1:-$REPO/build/blitzc}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

cat > "$TMP/doc_allocs.blz" <<'EOF'
@doc(purpose: "Shout a title into the ambient arena.")
pub fn shout(title: string) -> string allocs
    return title.toUpper(ambient)
end

@doc(purpose: "Add two numbers.")
pub fn add(a: i64, b: i64) -> i64
    return a + b
end

fn main()
    with arena(256) as a
        println(shout("x"))
    end
    println(add(1, 2))
end
EOF

OUT=$(cd "$REPO" && "$BLITZC" doc "$TMP/doc_allocs.blz" 2>/dev/null) || fail "blitz doc failed"
SHOUT=$(printf '%s\n' "$OUT" | sed -n '/^## pub fn shout/,/^## /p' | grep '^\*\*Effects')
ADD=$(printf '%s\n' "$OUT" | sed -n '/^## pub fn add/,/^## /p' | grep '^\*\*Effects')
grep -q "allocs" <<< "$SHOUT" || fail "an allocs function must not be badged pure: [$SHOUT]"
grep -q "pure" <<< "$ADD" || fail "a pure function must still read pure: [$ADD]"
grep -q '(`println`, `println`)' <<< "$OUT" && fail "the banner names println twice"
exit 0
