#!/usr/bin/env bash
# A copy refuses a type whose `clone` the program wrote, also where that function is
# private to the type's module, so that its name carries the module (E_NO_COPY,
# #1208); and a private function that only ends in the same name is not one.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_copy_private.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
mkdir -p "$TMP/lib"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

cat > main.blz <<'BLZ'
import "lib/w.blz"

fn main()
    mut v: Vec<W> = Vec.new(ambient, 1)
    v.push(W_make(1))
    const c: Vec<W> = v.clone(ambient)
    println(c.length)
end
BLZ
module() {  # <name of the private function>
    cat > lib/w.blz <<BLZ
pub struct W
    n: i64
end

pub fn W_make(n: i64) -> W
    return W { n: n + W_seen() }
end

fn W_seen() -> i64
    mut w: W = W { n: 0 }
    return $1(&w, ambient_free()).n
end

fn ambient_free() -> *Arena
    return null
end

fn $1(w: *W, a: *Arena) -> W
    return W { n: w.n }
end
BLZ
}

module W_clone
out="$("$BLITZC" main.blz out.c 2>&1)" && fail "a private clone in the type's module is passed over" "$out"
grep -q 'E_NO_COPY: `Vec_clone<W>` copies what it is handed, and would copy `W`, and a copy does not call the `W_clone`' <<< "$out" || fail "refused, but not by E_NO_COPY naming the clone" "$out"

module W_again
out="$("$BLITZC" main.blz out.c 2>&1)" || fail "the twin with no clone is refused" "$out"

echo "copy: a private clone in the type's module is seen; its twin of another name is copied"
