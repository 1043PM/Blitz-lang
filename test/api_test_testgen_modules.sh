#!/usr/bin/env bash
# `blz testgen` writes one file per module (#740's DEBT(testgen-module-flatten),
# closed). The generated file COPIES what it tests (testgen_carry.blz), and two
# modules may each declare a private `Light`, `Shape` or `clamp_to`: one file
# holding both copies was a duplicate (E_DUP_TYPE), so testgen refused to write
# anything. Each module's tests, with what they carry, now go to a file of their
# own — the root module's to the output path, another module's beside it, named
# by its qualifier — and every file compiles and runs.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
REPO="$(pwd)"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_testgen_mods.XXXXXX")
trap 'rm -rf "$DIR"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }

mkdir -p "$DIR/a" "$DIR/b"
for m in a b; do cat > "$DIR/$m/lib.blz" <<SRC
machine Light
    state Off terminal
    state On
    on flip: Off -> On
    on shutdown: On -> Off
end

union Shape
    Circle(i64)
    Empty
end

fn limit() -> i64
    return 3
end

fn clamp_to(n: i64) -> i64
    require n >= 0
    require n <= limit()
    return n
end

pub fn ${m}_go() -> i64
    mut l = Light { state: Light.Off }
    if l.flip().ok == false return 0 end
    const s = Shape.Circle(1)
    match s
        case Shape.Circle(r) => return r + clamp_to(1)
        case Shape.Empty => return 0
    end
end
SRC
done
cat > "$DIR/main.blz" <<'SRC'
import "a/lib.blz"
import "b/lib.blz"

machine Door
    state Shut terminal
    state Open
    on open: Shut -> Open
    on close: Open -> Shut
end

fn main()
    println(a_go() + b_go())
end
SRC

OUT=$(cd "$DIR" && BLITZ_HOME="$REPO" "$BLITZC" testgen main.blz 2>&1) || fail "testgen refused two modules' same-named privates: $OUT"
[ "$OUT" = "Generated 14 tests -> testgen_output.blz, testgen_output.mod_a.blz, testgen_output.mod_b.blz" ] \
    || fail "one file per module, the root's first (got: $OUT)"
for f in testgen_output.blz testgen_output.mod_a.blz testgen_output.mod_b.blz; do
    [ -f "$DIR/$f" ] || fail "$f was not written"
    if grep -qE '(^|[^A-Za-z0-9_])([Mm]od_[a-z0-9_]*__)' "$DIR/$f"; then fail "$f names a module-qualified C spelling"; fi
    RUN=$(cd "$DIR" && BLITZ_HOME="$REPO" "$REPO/blitz.sh" test "$f" 2>&1 | tail -1)
    case "$RUN" in *"0 failed"*) ;; *) fail "$f does not run green: $RUN" ;; esac
done
grep -q '^machine Light' "$DIR/testgen_output.mod_a.blz" || fail "module a's file tests its own machine"
if grep -q '^machine Light' "$DIR/testgen_output.blz"; then fail "the root's file must not carry a module's private machine"; fi
grep -q '^machine Door' "$DIR/testgen_output.blz" || fail "the root's file tests the root's machine"

JSON=$(cd "$DIR" && BLITZ_HOME="$REPO" "$BLITZC" testgen main.blz --json 2>&1)
case "$JSON" in *'"files":["testgen_output.blz","testgen_output.mod_a.blz","testgen_output.mod_b.blz"]'*) ;; *) fail "--json names the files written (got: $JSON)" ;; esac

# A program of one module writes one file, as it always did.
mkdir -p "$DIR/one"
cp "$DIR/a/lib.blz" "$DIR/one/main.blz"
printf '\nfn main()\n    println(a_go())\nend\n' >> "$DIR/one/main.blz"
OUT=$(cd "$DIR/one" && BLITZ_HOME="$REPO" "$BLITZC" testgen main.blz 2>&1) || fail "a one-module program: $OUT"
[ "$OUT" = "Generated 6 tests -> testgen_output.blz" ] || fail "a one-module program writes one file (got: $OUT)"
echo "testgen modules: ok"
