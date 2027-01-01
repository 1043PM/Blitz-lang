#!/usr/bin/env bash
# A string is built only by its constructors, in std/ too. std/ is exempt from
# the read-only rule for a Vec's fields (it maintains their invariant), but a
# string's length word carries the tag that makes a read after its arena's
# reset stop, and a hand-built word can leave it out. So in a std/ file:
#   1. a `string { … }` literal is E_STRING_LITERAL, naming that std/ file;
#   2. a write to a string's `length` is E_READONLY_FIELD;
#   3. the control: the same file with String.placed and s.view compiles, and
#      a read of its result after the arena's reset stops.
# The std/ tree is a copy of the checkout's with one file added, read through
# $BLITZ_HOME. Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
. "$REPO/tools/cflags.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_strlit_std.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

mkdir -p "$TMP/home" "$TMP/run"
cp -r "$REPO/std" "$REPO/lib" "$TMP/home/"
main='import "std/forge.blz"

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    const s: string = forge(&a)
    a.reset()
    println(s)
end
'
printf '%s' "$main" > "$TMP/run/main.blz"
cd "$TMP/run" || fail "cannot enter $TMP/run"

# 1. A literal in std/.
cat > "$TMP/home/std/forge.blz" <<'EOF'
import "std/string.blz"

pub fn forge(a: *Arena) -> string
    mut p: *u8 = a.allocBytes(4)
    raw(p[0]) = 104
    raw(p[1]) = 105
    return string { data: p, length: 2 }
end
EOF
OUT=$(BLITZ_HOME="$TMP/home" "$BLITZC" main.blz out.c 2>&1)
grep -q "E_STRING_LITERAL" <<< "$OUT" || fail "a string literal in a std/ file is not E_STRING_LITERAL" "$OUT"
grep -q "std/forge.blz" <<< "$OUT" || fail "E_STRING_LITERAL does not name the std/ file" "$OUT"

# 2. A write to a string's length in std/.
cat > "$TMP/home/std/forge.blz" <<'EOF'
import "std/string.blz"

pub fn forge(a: *Arena) -> string
    mut s: string = "hi".concat(a, "!")
    s.length = 2
    return s
end
EOF
OUT=$(BLITZ_HOME="$TMP/home" "$BLITZC" main.blz out.c 2>&1)
grep -q "E_READONLY_FIELD" <<< "$OUT" || fail "a write to a string's length in a std/ file is not E_READONLY_FIELD" "$OUT"

# 3. The control: the constructors compile, and the string they build is checked.
cat > "$TMP/home/std/forge.blz" <<'EOF'
import "std/string.blz"

pub fn forge(a: *Arena) -> string
    mut p: *u8 = a.allocBytes(4)
    raw(p[0]) = 104
    raw(p[1]) = 105
    raw(p[2]) = 33
    const s: string = String.placed(p, 3)
    return s.view(0, 2)
end
EOF
# The lifetime family is ablated, so that the runtime check is what is tested.
OUT=$(BLITZ_ABLATE="L015,L018,L021,L001,L001-C" BLITZ_HOME="$TMP/home" "$BLITZC" main.blz out.c 2>&1) \
    || fail "the constructors do not compile in a std/ file" "$OUT"
gcc $BLZ_CSEM -I "$TMP/home/lib" out.c -o prog -O0 -lm -w -lpthread || fail "gcc rejected the control"
RUN=$(./prog 2>&1); rc=$?
[ "$rc" -ne 0 ] && grep -q "stale: a string read at" <<< "$RUN" \
    || fail "a view built by the constructors, read after its arena's reset, did not stop (exit $rc)" "$RUN"

echo "PASS: a string is built only by its constructors, in std/ too"
