#!/usr/bin/env bash
# The precompiled runtime header (tools/pch.sh): a native compile of emitted C
# reads the unit's prefix — its text through `#include <preamble.h>` — through
# a .gch keyed by the compiler, its flags and that prefix, and valid only while
# every file it was built from is the one it was (inode, size, both times). Every
# direction is proven on a copy of the launcher, the runtime and the stdlib, so
# the real lib/ is never touched, once for each C compiler installed (gcc, and
# clang when present — the edit loop's compiler, BLZ_EDIT_CC in blitz.sh):
#   1. a run builds one, and a second run with the same flags finds it;
#   2. it is USED — a `#error` planted on the header's first line, with its
#      old size and timestamp kept and the entry told that it is the same file,
#      still compiles, which only a compile that never opened the header can do:
#      not to parse it, and not to skip it to its `#endif` either, which the stub
#      ahead of lib/ spares. Untold, the entry sees that edit by its change time;
#   3. it is never used STALE — the same edit with a new timestamp fails the
#      compile with the planted error, the defect that kept precompiled
#      headers out of the build (a stale .gch compiled such an edit clean);
#   4. nor when the edit is OLDER than the .gch — what a package manager's
#      install of a new libc looks like, and what a newer-than check missed;
#   5. a restored header builds a fresh one and runs again;
#   6. other flags are another cache entry (`--release`);
#   7. a unit that defines a macro before the include (`--trace`) has a prefix
#      of its own, so an entry of its own, and still traces;
#   8. (gcc) a .gch gcc refuses is read as text, the stub passing the include on
#      to the real header — a refused .gch costs time, never the build;
#   9. an entry whose compiler is gone — a test's temporary wrapper — is
#      deleted by the next build of any entry, so the cache does not grow by
#      one entry per run of such a test;
#  10. the runtime's own warnings are not lost: a comparison of two signs in the
#      header, which the front end judges only where it reads the header, fails
#      a unit compiled under -Werror=sign-compare whether the caller asks for the
#      precompiled prefix or not — there is none under a warning the header breaks
#      — and a caller that names no warning gets one, as before;
#  11. (clang) a header edited after the entry was checked and before the compile
#      reads it fails no build, in `run` and `test`, while an error
#      that the text has too is reported, once.
set -uo pipefail
BLITZC="${1:?usage: api_test_pch.sh <blitzc>}"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
# The one unit's header: a program built from units has another (tools/units.sh).
export BLITZ_UNITS=0
. "$REPO/tools/pch.sh"
unset BLZ_PCH_USED BLZ_PCH_UNITS   # what is asked here is asked of a planted header, and is no gate's
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

H="$TMP/home"
mkdir -p "$H/build"
cp "$REPO/blitz.sh" "$H/"
cp -r "$REPO/tools" "$REPO/lib" "$REPO/std" "$H/"
cp "$BLITZC" "$H/build/blitzc"
[ ! -x "$REPO/build/blz_run" ] || ln -s "$REPO/build/blz_run" "$H/build/blz_run"
cat > "$TMP/main.blz" <<'EOF'
fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    println(7)
end
EOF
run() { (cd "$TMP" && BLITZ_CC="$CC" "$H/blitz.sh" run main.blz "$@") > "$TMP/out" 2>&1; }
gchs() { find "$H/build/pch" -name prefix.h.gch 2>/dev/null | sort; }
cp "$H/lib/preamble.h" "$TMP/preamble.orig"
# The header's first line, replaced by a #error of the same length in bytes:
# outside its include guard, so any compile that opens the file stops on it.
LC_ALL=C awk -v msg='#error planted in the runtime header' '
    NR == 1 { if (length($0) < length(msg)) exit 1; s = msg; while (length(s) < length($0)) s = s " "; print s; next }
    { print }' "$TMP/preamble.orig" > "$TMP/preamble.planted" || fail "lib/preamble.h's first line is too short to plant in"
[ "$(stat -c %s "$TMP/preamble.planted")" = "$(stat -c %s "$TMP/preamble.orig")" ] || fail "the planted header is not the size of the original"

COMPILERS=(gcc)
command -v clang > /dev/null 2>&1 && COMPILERS+=(clang)
for CC in "${COMPILERS[@]}"; do
    rm -rf "$H/build/pch"
    cp "$TMP/preamble.orig" "$H/lib/preamble.h"

    # 1. built once, then found
    run || { cat "$TMP/out"; fail "$CC: the first run failed"; }
    grep -qx 7 "$TMP/out" || fail "$CC: the first run printed: $(cat "$TMP/out")"
    [ "$(gchs | wc -l)" -eq 1 ] || fail "$CC: a run left $(gchs | wc -l) precompiled headers, not 1"
    GCH=$(gchs)
    [ -s "$(dirname "$GCH")/deps" ] || fail "$CC: the precompiled header has no dependency list"
    grep -qx "$H/lib/preamble.h" "$(dirname "$GCH")/deps" || fail "$CC: the dependency list does not name the runtime header"
    grep -qx "$(readlink -f "$(command -v "$CC")")" "$(dirname "$GCH")/deps" || fail "$CC: the dependency list does not name the compiler"
    STAMP=$(stat -c %Y.%N "$GCH")
    run || fail "$CC: the second run failed"
    [ "$(stat -c %Y.%N "$GCH")" = "$STAMP" ] || fail "$CC: a second run with the same flags rebuilt the precompiled header"

    # 2. an edit that keeps the size and the timestamp is seen, by its change time;
    # and the entry is used: told that the planted header is the one it was made
    # from, it is compiled behind, and the header never opened
    touch -r "$H/lib/preamble.h" "$TMP/stamp"
    cp "$TMP/preamble.planted" "$H/lib/preamble.h"
    touch -r "$TMP/stamp" "$H/lib/preamble.h"
    if run; then fail "$CC: an edit of the header that keeps its size and timestamp was built with the old .gch"; fi
    grep -q 'planted in the runtime header' "$TMP/out" || fail "$CC: the failing compile does not report the planted error: $(head -5 "$TMP/out")"
    [ -e "$GCH" ] || fail "$CC: the entry is gone after a header that does not compile"
    mapfile -t DEPS < "$(dirname "$GCH")/deps"
    stat -L -c "$BLZ_PCH_STAT" -- "${DEPS[@]}" > "$(dirname "$GCH")/stamp"
    run || { cat "$TMP/out"; fail "$CC: with the .gch valid by size and timestamp the compile read the header — it is not in use"; }
    grep -qx 7 "$TMP/out" || fail "$CC: the run through the .gch printed: $(cat "$TMP/out")"

    # 3. never stale: the same edit, now newer than the .gch, is seen
    touch "$H/lib/preamble.h"
    if run; then fail "$CC: a planted #error in a header newer than the .gch compiled clean — a stale .gch was used"; fi
    grep -q 'planted in the runtime header' "$TMP/out" || fail "$CC: the failing compile does not report the planted error: $(head -5 "$TMP/out")"

    # 4. nor an edit OLDER than the .gch
    # (the planted line, and a size of its own)
    { cat "$TMP/preamble.planted"; printf '// an older edit\n'; } > "$H/lib/preamble.h"
    touch -d '2001-01-01 00:00:00' "$H/lib/preamble.h"
    [ "$H/lib/preamble.h" -ot "$GCH" ] || fail "$CC: could not date the header before the .gch"
    if run; then fail "$CC: a planted #error in a header OLDER than the .gch compiled clean — a stale .gch was used"; fi
    grep -q 'planted in the runtime header' "$TMP/out" || fail "$CC: the failing compile does not report the planted error: $(head -5 "$TMP/out")"

    # 5. restored: a fresh one is built and runs
    cp "$TMP/preamble.orig" "$H/lib/preamble.h"
    run || { cat "$TMP/out"; fail "$CC: the run after restoring the header failed"; }
    grep -qx 7 "$TMP/out" || fail "$CC: the restored run printed: $(cat "$TMP/out")"
    [ "$GCH" -nt "$H/lib/preamble.h" ] || fail "$CC: the precompiled header was not rebuilt after the header changed"

    # 6. other flags, other entry
    run --release || { cat "$TMP/out"; fail "$CC: the release run failed"; }
    [ "$(gchs | wc -l)" -eq 2 ] || fail "$CC: a --release run did not get a precompiled header of its own ($(gchs | wc -l) entries)"

    # 7. a macro before the include: a prefix of its own, and the trace is there
    run --trace=arenas || { cat "$TMP/out"; fail "$CC: the traced run failed"; }
    grep -qx 7 "$TMP/out" || fail "$CC: the traced run printed: $(cat "$TMP/out")"
    grep -q '"trace":"arena","op":"create"' "$TMP/out" || fail "$CC: the traced run wrote no trace record — a .gch built without BLITZ_TRACE was used: $(head -3 "$TMP/out")"
    [ "$(gchs | wc -l)" -eq 3 ] || fail "$CC: a --trace run did not get a precompiled prefix of its own ($(gchs | wc -l) entries)"
    gchs | sed 's/\.gch$//' | xargs grep -qx '#define BLITZ_TRACE 1' || fail "$CC: no precompiled prefix carries the trace's macro"

    # 8. a .gch gcc refuses: the same size and timestamp, other bytes. (clang
    #    stops on a damaged .pch instead: it is only ever written atomically.)
    if [ "$CC" = gcc ]; then
        touch -r "$GCH" "$TMP/stamp"
        head -c "$(stat -c %s "$GCH")" /dev/zero > "$GCH"
        touch -r "$TMP/stamp" "$GCH"
        run || { cat "$TMP/out"; fail "gcc: with a .gch gcc refuses the compile failed — the stub did not pass the include on"; }
        grep -qx 7 "$TMP/out" || fail "gcc: the run past a refused .gch printed: $(cat "$TMP/out")"
    fi
done

# 9. swept
rm -rf "$H/build/pch"
mkdir -p "$TMP/wrap"
# (gcc finds what it is made of beside the folder it is in.)
mkdir -p "$TMP/wrap/bin"
GCC=$(readlink -f "$(command -v gcc)")
cp "$GCC" "$TMP/wrap/bin/gcc"
for d in lib libexec; do [ ! -d "${GCC%/*/*}/$d" ] || ln -s "${GCC%/*/*}/$d" "$TMP/wrap/$d"; done
CC="$TMP/wrap/bin/gcc"
run || { cat "$TMP/out"; fail "the run by a compiler of one's own failed"; }
[ "$(gchs | wc -l)" -eq 1 ] || fail "the run by a compiler of one's own left $(gchs | wc -l) entries, not 1"
WRAPPED=$(gchs)
rm -rf "$TMP/wrap"
CC=gcc
run || { cat "$TMP/out"; fail "the run after that compiler was removed failed"; }
[ -e "$WRAPPED" ] && fail "an entry whose compiler is gone survived the next build"
[ "$(gchs | wc -l)" -eq 1 ] || fail "after the sweep $(gchs | wc -l) entries are left, not 1"

# 9b. a script that starts the compiler has none: what it adds, and what that depends on, no key has. The script
# is on PATH by the compiler's own name, too, and finds that by the name alone.
mkdir -p "$TMP/adds"
for cc in "${COMPILERS[@]}"; do
    printf '#!/bin/sh\nPATH="${PATH#*:}"; %s $MY_FLAGS "$@"\n' "$cc" > "$TMP/adds/$cc"
    chmod +x "$TMP/adds/$cc"
    rm -rf "$H/build/pch"
    for n in 1 2; do
        printf 'long write(int, const void *, unsigned long);\nstatic void __attribute__((constructor)) says_(void) { (void)!write(1, "adds %s\\n", 7); }\n' "$n" > "$TMP/adds/$n.h"
        CC=$cc
        PATH="$TMP/adds:$PATH" MY_FLAGS="-include $TMP/adds/$n.h" run || { cat "$TMP/out"; fail "$cc: the run by a script that adds a header failed"; }
        grep -qx "adds $n" "$TMP/out" || fail "$cc: a script added header $n, and the run printed: $(cat "$TMP/out")"
    done
    [ "$(gchs | wc -l)" -eq 0 ] || fail "$cc: a header was kept for a script that starts the compiler"
done
CC=gcc

# 10. the runtime's own warnings
{ sed '$d' "$TMP/preamble.orig"; printf 'static inline int zz_signs(int n) { unsigned u = 3; return n < u; }\n'; tail -n 1 "$TMP/preamble.orig"; } > "$H/lib/preamble.h"
grep -q '^#endif' <<< "$(tail -n 1 "$TMP/preamble.orig")" || fail "lib/preamble.h does not end with its guard's #endif: the planted comparison is outside it"
printf '#include <preamble.h>\nint main(void) { return zz_signs(4); }\n' > "$TMP/unit.c"
for CC in "${COMPILERS[@]}"; do
    judged() {   # <flags...>: does the unit compile, its prefix precompiled where there is one; ENTRY says whether there was
        ENTRY=$(blz_pch_args "$CC" "$H/lib" "$TMP/warned" "$TMP/unit.c" $BLZ_CSEM -O0 "$@")
        "$CC" $BLZ_CSEM -O0 "$@" $ENTRY -I "$H/lib" -c "$TMP/unit.c" -o "$TMP/unit.o" > "$TMP/out" 2>&1
    }
    if judged -Werror=sign-compare; then fail "$CC: a comparison of two signs in the runtime compiled clean under -Werror=sign-compare (precompiled: ${ENTRY:-no})"; fi
    grep -q 'sign' "$TMP/out" || fail "$CC: the unit failed for another reason: $(head -3 "$TMP/out")"
    judged -w || { cat "$TMP/out"; fail "$CC: the same unit under -w failed"; }
    [ -n "$ENTRY" ] || fail "$CC: -w got no precompiled prefix"
    judged || { cat "$TMP/out"; fail "$CC: the same unit with no warning named failed"; }
    [ -n "$ENTRY" ] || fail "$CC: a caller that names no warning got no precompiled prefix"
done

# 11. edited between the check and the compile: by a script in the compiler's place, once a run. It says of itself
# that it is what compiles, or nothing would be kept for it (9b).
if command -v clang > /dev/null 2>&1; then
    cp "$TMP/preamble.orig" "$H/lib/preamble.h"
    mkdir -p "$TMP/late"
    cat > "$TMP/late/clang" <<EOF
#!/bin/sh
case " \$* " in
*" -### "*) "$(command -v clang)" "\$@" 2>&1 | sed "s#\"[^\" ]*\" \"-cc1\" #\"\$0\" \"-cc1\" #" >&2; exit 0 ;;
*" c-header "*) ;;
*" -include "*) echo late >> "$TMP/late/n"; echo "// \$(wc -l < "$TMP/late/n")" >> "$H/lib/preamble.h" ;;
esac
exec "$(command -v clang)" "\$@"
EOF
    chmod +x "$TMP/late/clang"
    printf 'test "seven"\n    assert(3 + 4 == 7)?\nend\n' > "$TMP/seven.blz"
    late() {   # <what> <command...>: it passes, and the header was edited under it
        local what="$1" n; shift
        n=$(cat "$TMP/late/n" 2> /dev/null | wc -l)
        (cd "$TMP" && PATH="$TMP/late:$PATH" "$H/blitz.sh" "$@") > "$TMP/out" 2>&1 || { cat "$TMP/out"; fail "$what: a header edited while the program compiled failed it"; }
        [ "$(wc -l < "$TMP/late/n")" -gt "$n" ] || fail "$what: nothing was compiled behind a precompiled header, so nothing was asked"
    }
    late "run" run main.blz
    grep -qx 7 "$TMP/out" && [ "$(wc -l < "$TMP/out")" -eq 1 ] || fail "run, the header edited under it, printed: $(cat "$TMP/out")"
    late "test" test seven.blz
    ENTRY=$(blz_pch_args clang "$H/lib" "$TMP/late/cache" "$TMP/unit.c" $BLZ_CSEM -O0 -w)
    [ -n "$ENTRY" ] || fail "clang: no precompiled prefix for the unit that does not compile"
    printf '#include <preamble.h>\nint main(void) { return not_there; }\n' > "$TMP/bad.c"
    if blz_pch_compile "$ENTRY" clang $BLZ_CSEM -O0 -w -I "$H/lib" -c "$TMP/bad.c" -o "$TMP/bad.o" > "$TMP/out" 2>&1; then fail "clang: a unit that does not compile passed"; fi
    [ "$(grep -c "undeclared identifier 'not_there'" "$TMP/out")" -eq 1 ] || { cat "$TMP/out"; fail "clang: the unit's own error is not reported once"; }
fi

echo "PASS: the precompiled prefix is built once per compiler, flag set and prefix, used while valid, never used stale — newer, older or dated the same —, never what fails a build, never in place of a warning the header breaks, and swept once its compiler is gone (${COMPILERS[*]})"
