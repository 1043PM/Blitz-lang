#!/usr/bin/env bash
# An FFI DECLARATION is an empty-bodied `fn` whose name the registry lists
# (CodeGen_is_ffi_decl); codegen emits nothing for it. A function with a Blitz
# BODY under a listed name is a function like any other: its prototype and its
# body are emitted. Codegen used to skip on the name alone, so such a body was
# dropped and its calls linked against the C function of that name, or nothing.
#
# The case this protects: a std/ function that stops being a C function and
# becomes a Blitz function over a C leaf (#230's File_exists) while the
# compiler one checkpoint older still lists its name.
#
# Outside std/ a declaration under an FFI name is rejected (tc_ffi.blz), so the
# shape is built where it can exist: a private copy of std/ and lib/ in which
# one listed function loses its C implementation and gains a Blitz body. Which
# function is immaterial; OS_ignoreSigpipe is used because it takes nothing.
# EVIDENCE(arch-ffi-registry): a listed name with a Blitz body keeps its body, and the empty declaration is left to the runtime
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
# EVIDENCE(arch-ffi-places): codegen emits nothing for an empty-bodied declaration under a listed name
. "$REPO/tools/cflags.sh"
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

NAME=OS_ignoreSigpipe
HOMEDIR="$TMP/home"
mkdir -p "$HOMEDIR" "$TMP/work"
cp -r "$REPO/std" "$HOMEDIR/std"
cp -r "$REPO/lib" "$HOMEDIR/lib"

# Premises, checked rather than assumed: the name is listed, std/ declares it
# with no body, and lib/ implements it in C.
grep -qF "\"$NAME\"" < <(awk '/^fn CodeGen_is_ffi_builtin/,/^end[[:space:]]*$/' "$REPO"/src/ffi_registry.blz) \
    || fail "$NAME is no longer in CodeGen_is_ffi_builtin — pick another listed name"
grep -qE "^[A-Za-z_][^(;=]* $NAME\([^;]*\{" "$HOMEDIR/lib/preamble.h" \
    || fail "$NAME has no C implementation in lib/preamble.h — pick another listed name"

# The C implementation leaves the name (every mention, so lib/ stays coherent)…
sed -i "s/\b$NAME\b/${NAME}_was_c/g" "$HOMEDIR"/lib/*.h
# …and the std/ declaration gains a Blitz body. The line that states what its C
# keeps and frees goes with the C: a body answers for itself (E_FREES_PARAM).
# EVIDENCE(contrib-needs): a test of the suite runs perl
# EVIDENCE(source-needs): a test of the suite runs perl
# EVIDENCE(contrib-ffi): codegen emits nothing for a declaration under a listed name
perl -0pi -e "s/\n(?:\@(?:keeps|frees)\([a-z_, ]*\) ?)+(?=\npub fn $NAME\()//" "$HOMEDIR/std/os.blz"
perl -0pi -e "s/(\npub fn $NAME\(\)[^\n]*\n)end\n/\$1    println(\"the Blitz body ran\")\nend\n/ or exit 3" "$HOMEDIR/std/os.blz" \
    || fail "std/os.blz no longer declares $NAME as an empty-bodied fn"

cat > "$TMP/work/p.blz" <<'B'
import "std/os.blz"

fn main()
    OS.ignoreSigpipe()?
    println("after")
end
B

cd "$TMP/work" || fail "cannot cd"
BLITZ_HOME="$HOMEDIR" "$BLITZC" p.blz p.c > fe.log 2>&1 || { cat fe.log; fail "front end rejected a Blitz-bodied function under an FFI name in std/"; }
# Both halves of the emission: the prototype and the definition.
[ "$(grep -cE "^Result_void __blitz_own_$NAME\(.*\);" p.c)" -eq 1 ] || fail "no forward declaration of $NAME was emitted"
[ "$(grep -cE "^Result_void __blitz_own_$NAME\(.*\) \{" p.c)" -eq 1 ] || fail "the body of $NAME was not emitted (codegen skipped it on its name)"
gcc $BLZ_CSEM -I "$HOMEDIR/lib" p.c -o p -O0 -lm -w 2> gcc.log || { head -5 gcc.log; fail "gcc rejected the program"; }
out="$(./p)"
[ "$out" = "$(printf 'the Blitz body ran\nafter')" ] || { echo "$out"; fail "the Blitz body did not run"; }

# The other direction: against the UNTOUCHED std/ and lib/ the same program
# emits no definition of the name — the empty declaration is still skipped,
# and the C implementation answers the call.
BLITZ_HOME="$REPO" "$BLITZC" p.blz q.c > fe2.log 2>&1 || { cat fe2.log; fail "front end rejected the program against the real std/"; }
if grep -qE "^Result_void (__blitz_own_)?$NAME\(" q.c; then fail "an empty FFI declaration was emitted"; fi
gcc $BLZ_CSEM -I "$REPO/lib" q.c -o q -O0 -lm -w 2> gcc2.log || { head -5 gcc2.log; fail "gcc rejected the program against the real lib/"; }
[ "$(./q)" = "after" ] || fail "the C implementation did not answer the call"
echo "PASS api_test_ffi_bodied_builtin.sh"
