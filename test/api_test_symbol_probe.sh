#!/usr/bin/env bash
# The symbol probe (src/codegen_symprobe.blz, tools/symbol_probe.sh): every name
# the emitted C uses in call, type or field position resolves to a registry
# codegen owns.
#
# Why each assertion exists:
#
#   1. THE PROBE FIRES. A clean unit is reported clean, and one planted escape
#      per position (a bare method name, an undeclared type, a field no owned
#      aggregate has) is each reported — so the zero `blz check` requires is a
#      measurement, not a probe that never looks.
#
#   2. THE REGISTRIES COVER WHAT CODEGEN SYNTHESIZES. A monomorphized function
#      body, a Result instance's `Ok_<T>`/`Error_<T>`, a resource's
#      `<R>_newTracked` and a union's payload members are each used by a
#      program here, and the probe must find every one owned. Each was
#      a name codegen wrote without recording, which CodeGen_ufcs_symbol_known
#      could not answer for.
#
#   3. A std/ MODULE IMPORTS WHAT IT CALLS. `String_concat` and `String_slice`
#      were seeded into the typechecker's root scope although only
#      std/string.blz declares them, so a std/ module that called them without
#      the import compiled and handed GCC an implicit declaration with its
#      arguments in the wrong order — std/path.blz did, found by the probe. A
#      module laid out like std/ (no prelude) must now be E_NOT_IMPORTED, and
#      compile once it imports std/string.blz.
#
# Needs the api_test shape: the subject is the emitted C and a std/ directory
# laid out around the module, which an in-process harness never sees.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
BLITZC="$REPO/build/blitzc"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

# 1. non-vacuity
"$REPO/tools/symbol_probe.sh" "$BLITZC" --self-test >/dev/null 2>"$TMP/self.err" \
    || { cat "$TMP/self.err"; fail "the probe's self-test failed"; }

# 2. every synthesized name a program uses is owned
cat > "$TMP/synth.blz" <<'EOF'
union Shape
    Circle(i64)
    Square(i64)
end

resource Handle
    fd: i64
end

fn Handle_close(self: *Handle)
end

generic fn twice<T>(x: T) -> T
    return x + x
end

fn parse(n: i64) -> Result<i64>
    if n < 0 return Error(NumberError.OutOfRange, "negative") end
    return Ok(n)
end

fn area(s: Shape) -> i64
    match s
        case Shape.Circle(r) => return 3 * r * r
        case Shape.Square(w) => return w * w
    end
end

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    mut h: *Handle = Handle_newTracked(&a)
    h.fd = 3
    const p: i64 = parse(4) ?? 0
    println(twice<i64>(h.fd) + area(Shape.Circle(2)) + p)
end
EOF
BLITZ_SYMBOL_PROBE=1 "$BLITZC" "$TMP/synth.blz" "$TMP/synth.c" 2> "$TMP/synth.err" >/dev/null \
    || { cat "$TMP/synth.err"; fail "the synthesized-names program did not compile"; }
grep -q '^SYMPROBE_SUMMARY' "$TMP/synth.err" || fail "no probe summary for the synthesized-names program"
if grep -q '^SYMPROBE	' "$TMP/synth.err"; then
    grep '^SYMPROBE	' "$TMP/synth.err"
    fail "a name codegen synthesized is owned by no registry"
fi
for want in "twice_i64(" "Ok_i64(" "Handle_newTracked(" ".payload.Circle"; do
    grep -qF "$want" "$TMP/synth.c" \
        || fail "the program no longer emits '$want', so this test no longer covers it"
done

# 3. a std/ module that calls std/string without importing it
mkdir -p "$TMP/home"
cp -r "$REPO/std" "$REPO/lib" "$TMP/home/"
cat > "$TMP/home/std/zz_probe.blz" <<'EOF'
pub fn zz_head(arena: *Arena, a: string) -> string
    return a.slice(arena, 0, 1).concat(arena, "!")
end
EOF
( cd "$TMP/home" && BLITZ_HOME="$TMP/home" "$BLITZC" std/zz_probe.blz "$TMP/zz.c" ) > "$TMP/zz.err" 2>&1 \
    && fail "a std/ module calling String_slice without importing std/string.blz compiled"
grep -q "E_NOT_IMPORTED.*String_slice" "$TMP/zz.err" \
    || { cat "$TMP/zz.err"; fail "expected E_NOT_IMPORTED naming String_slice"; }
sed -i '1i import "std/string.blz"' "$TMP/home/std/zz_probe.blz"
( cd "$TMP/home" && BLITZ_HOME="$TMP/home" BLITZ_SYMBOL_PROBE=1 "$BLITZC" std/zz_probe.blz "$TMP/zz.c" ) > "$TMP/zz.err" 2>&1 \
    || { cat "$TMP/zz.err"; fail "the std/ module with its import did not compile"; }
grep -q '^SYMPROBE	' "$TMP/zz.err" && { cat "$TMP/zz.err"; fail "the imported module emits an unowned name"; }
gcc $BLZ_CSEM -c -I "$TMP/home/lib" "$TMP/zz.c" -o "$TMP/zz.o" -w 2> "$TMP/gcc.err" \
    || { cat "$TMP/gcc.err"; fail "the std/ module's emitted C does not compile"; }

echo "PASS: symbol probe — fires on planted escapes, owns every synthesized name, std/ imports what it calls"
