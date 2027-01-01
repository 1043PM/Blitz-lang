#!/usr/bin/env bash
# The prelude's edges — the cases an in-repo `test/*.blz` cannot reach, because
# every one of them depends on WHERE the compiler finds std/ or on a manifest:
#
#   1. E_PRELUDE_MISSING — no std/ under $BLITZ_HOME:
#      the prelude cannot be loaded, and saying so beats a wall of E_UNKNOWN_FN
#      for `println`.
#   2. E_PRELUDE_LINE — a project whose blitz.toml names a language line this
#      compiler does not implement: the prelude is defined per line (R66
#      P5), so there is no answer to "what is in scope" to guess. The line just
#      before the compiler's own is one of them.
#   3. A std/ module (which gets NO prelude) that writes an f-string or
#      @derive(Show) without importing std/string.blz is E_NOT_IMPORTED, naming
#      the construct — not GCC's `unknown type name 'StringBuilder'`. It needs a
#      std/ directory of its own, so it runs against a copy under $BLITZ_HOME.
#   4. The same module compiled as the ROOT, where no file of the program
#      declares StringBuilder at all: the module to import is read off std/ on
#      disk, so the fix still names std/string.blz.
#   5. The positive controls: the copied std/ compiles an ordinary program, and a
#      std/ module that DOES import std/string.blz is accepted.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && [ ! -f "$BLITZC" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

cat > "$TMP/hello.blz" <<'EOF'
fn main()
    println("hi")
end
EOF

# ── 1. no std/ anywhere ──────────────────────────────────────────────────────
mkdir -p "$TMP/nowhere"
OUT=$(cd "$TMP/nowhere" && BLITZ_HOME="$TMP/nowhere" "$BLITZC" run "$TMP/hello.blz" "$TMP/h.c" 2>&1) \
    && fail "a compiler with no std/ to read compiled a program that needs the prelude"
grep -q "E_PRELUDE_MISSING" <<< "$OUT" || fail "expected E_PRELUDE_MISSING, got: $OUT"
# …and the SAME program compiles once BLITZ_HOME points at the checkout.
(cd "$TMP/nowhere" && BLITZ_HOME="$REPO" "$BLITZC" run "$TMP/hello.blz" "$TMP/h.c" > "$TMP/h.log" 2>&1) \
    || fail "hello.blz did not compile with BLITZ_HOME set: $(cat "$TMP/h.log")"

# ── 2. a manifest naming another language line ───────────────────────────────
# 0.7 is the line BEFORE the prelude: its programs import std/io and rely on
# program-wide scope, so they cannot be compiled under the prelude's rules.
OWN=$("$BLITZC" --version | awk '{print $2}' | cut -d. -f1-2)
[ -n "$OWN" ] || fail "could not read the compiler's language line"
mkdir -p "$TMP/proj"
printf '[package]\nname = "oldline"\nversion = "0.1.0"\nblitz = "0.7"\n' > "$TMP/proj/blitz.toml"
cp "$TMP/hello.blz" "$TMP/proj/main.blz"
OUT=$(cd "$TMP/proj" && BLITZ_HOME="$REPO" "$BLITZC" run main.blz out.c 2>&1) \
    && fail "a project on language line 0.7 compiled under the $OWN prelude"
grep -q "E_PRELUDE_LINE" <<< "$OUT" || fail "expected E_PRELUDE_LINE, got: $OUT"
# The line just before the compiler's own (0.9 on a 0.10 compiler) is refused
# too, and the message names the line this compiler implements: a compiler
# implements its own line only, because std/ on it is that line's surface.
# Derived from OWN, and compared as numbers — 0.10 - 1 is 0.9, not 0.0.
PREV=$(awk -F. '{ print $1 "." ($2 - 1) }' <<< "$OWN")
printf '[package]\nname = "prevline"\nversion = "0.1.0"\nblitz = "%s"\n' "$PREV" > "$TMP/proj/blitz.toml"
OUT=$(cd "$TMP/proj" && BLITZ_HOME="$REPO" "$BLITZC" run main.blz out.c 2>&1) \
    && fail "a project on the previous language line $PREV compiled under the $OWN prelude"
grep -q "E_PRELUDE_LINE: this program targets language line $PREV .* this compiler implements line $OWN " <<< "$OUT" \
    || fail "expected E_PRELUDE_LINE naming $PREV and $OWN, got: $OUT"
# The control: the compiler's own line is accepted.
printf '[package]\nname = "curline"\nversion = "0.1.0"\nblitz = "%s"\n' "$OWN" > "$TMP/proj/blitz.toml"
(cd "$TMP/proj" && BLITZ_HOME="$REPO" "$BLITZC" run main.blz out.c > "$TMP/p.log" 2>&1) \
    || fail "a project on the compiler's own line was rejected: $(cat "$TMP/p.log")"

# ── 3/4/5. a std/ module without the prelude ─────────────────────────────────
HOME_DIR="$TMP/home"
mkdir -p "$HOME_DIR/std"
cp "$REPO"/std/*.blz "$HOME_DIR/std/"
# (A library is both halves: std/ and lib/.)
ln -s "$REPO/lib" "$HOME_DIR/lib"
cat > "$HOME_DIR/std/fmtnoimport.blz" <<'EOF'
pub fn Fmt_greet(arena: *Arena, name: string) -> string
    return f"hello {name}"
end
EOF
cat > "$HOME_DIR/std/shownoimport.blz" <<'EOF'
@derive(Show)
pub struct ShowPoint
    x: i64
end
EOF
cat > "$HOME_DIR/std/fmtimport.blz" <<'EOF'
import "std/string.blz"

pub fn Fmt_ok(arena: *Arena, name: string) -> string
    return f"hello {name}"
end
EOF
mkdir -p "$TMP/work"
cat > "$TMP/work/use_fmt.blz" <<'EOF'
import "std/fmtnoimport.blz"

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    println(Fmt_greet(&a, "x"))
end
EOF
cat > "$TMP/work/use_show.blz" <<'EOF'
import "std/shownoimport.blz"

fn main()
    const p = ShowPoint { x: 1 }
    println(p.x)
end
EOF
cat > "$TMP/work/use_ok.blz" <<'EOF'
import "std/fmtimport.blz"

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    println(Fmt_ok(&a, "x"))
end
EOF
run_home() { (cd "$TMP/work" && BLITZ_HOME="$HOME_DIR" "$BLITZC" run "$@" 2>&1); }

(cd "$TMP/work" && BLITZ_HOME="$HOME_DIR" "$BLITZC" run "$TMP/hello.blz" "$TMP/h2.c" > "$TMP/h2.log" 2>&1) \
    || fail "the copied std/ does not compile hello.blz: $(cat "$TMP/h2.log")"
(cd "$TMP/work" && BLITZ_HOME="$HOME_DIR" "$BLITZC" run use_ok.blz ok.c > "$TMP/ok.log" 2>&1) \
    || fail "a std/ module that imports std/string.blz was rejected: $(cat "$TMP/ok.log")"

OUT=$(run_home use_fmt.blz f.c) && fail "an f-string in a std/ module without std/string.blz compiled"
grep -q "fmtnoimport.blz:2: E_NOT_IMPORTED: an f-string lowers to 'StringBuilder', declared in std/string.blz" <<< "$OUT" \
    || fail "expected E_NOT_IMPORTED naming the f-string, got: $OUT"
grep -q 'import "std/string.blz"' <<< "$OUT" || fail "the fix does not name std/string.blz: $OUT"
grep -q "unknown type name" <<< "$OUT" && fail "the missing import reached GCC: $OUT"

OUT=$(run_home use_show.blz s.c) && fail "@derive(Show) in a std/ module without std/string.blz compiled"
grep -q "shownoimport.blz:.*E_NOT_IMPORTED: @derive(Show) lowers to 'StringBuilder'" <<< "$OUT" \
    || fail "expected E_NOT_IMPORTED naming @derive(Show), got: $OUT"

# The module as the ROOT: no file of this program declares StringBuilder.
OUT=$(run_home "$HOME_DIR/std/fmtnoimport.blz" r.c) && fail "a std/ root with an f-string and no std/string.blz compiled"
grep -q "E_NOT_IMPORTED: an f-string lowers to 'StringBuilder', declared in std/string.blz" <<< "$OUT" \
    || fail "the root case does not name std/string.blz: $OUT"

echo "PASS api_test_prelude.sh"
