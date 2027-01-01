#!/usr/bin/env bash
#
# EVERY SUITE PROGRAM IN test/ COMPILES AND LINKS WITH gcc -m32 -fwrapv, AND
# EVERY test/test_*.blz PASSES THERE AS IT DOES ON X86-64.
#
# WHY (#537). Neither gcc nor clang has `__int128` on a 32-bit target, and the
# i386 syscall table has `__NR_fstatat64` where x86-64 has `__NR_newfstatat`.
# A single implementation in `lib/` and `src/` must compile and link for 32-bit
# targets without `#ifdef __SIZEOF_INT128__` forks, and produce the exact same
# results at run time as x86-64, for every program, not only the ones that
# exercise the replaced arithmetic: a 32-bit time_t that wrapped dates past
# 2038 was found in a time test, not an overflow test.
#
# WHAT.
#   (1) Every program in `test/` that the suite compiles (`test/test_*.blz` and
#       the positive process fixtures in `test/main_programs/*.blz`) is compiled
#       and linked with `gcc -m32 -fwrapv` (`$BLZ_CSEM $BLZ_CSIZE`).
#   (2) Every `test/test_*` program is executed under `-m32` and must pass:
#       exit status 0, so every test block's own assertions hold there. The
#       verdict is the tests' assertions, not a byte comparison of what they
#       print: a test that prints from several threads prints in the order the
#       scheduler picks, on either target. A test that pins a 64-bit layout
#       fact (a pointer's size) fails here, and should state the rule instead.
#       The process fixtures in `test/main_programs/` are compiled only: the
#       API tests drive them with their inputs.
#
# FLOATS. The target is i386 with SSE2 arithmetic (`$I32`: `-m32 -msse2
# -mfpmath=sse`), not gcc's i386 default of x87. x87 evaluates every float
# expression at 80 bits and rounds only where C forces it, so neither an f32
# nor an f64 operation has its IEEE result at its own type there — `x + 0.2`
# on `x: f64 = 0.1` is not 0.30000000000000004, and test/test_f32_literal.blz
# fails five of six blocks — while every other 32-bit target Blitz meets
# (ARM VFP, RISC-V F/D, wasm32) rounds each operation as x86-64 does.
#
# TOOLCHAIN. Where `gcc -m32` (32-bit multilib) is absent, the check ends locally
# with the status of one that did not look, and fails under CI (which installs `gcc-multilib`
# in `.github/actions/blitz-gate-setup/action.yml`), as
# tools/unchecked.sh has it for every check.
#
# NON-VACUITY. `--self-test` puts a `__int128` declaration back into a scratch
# copy of `lib/preamble.h` and verifies that `gcc -m32 -fwrapv` rejects the
# emitted C of `test/test_overflow_forms.blz` naming `__int128`.
# It then runs a test that passes on x86-64 and fails on a 32-bit target (it
# pins a pointer's size to 8) through the same path as the suite's tests, and
# requires the failure to be reported.
#
# Usage:
#   tools/lint_i32_target.sh
#   tools/lint_i32_target.sh --self-test
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$SCRIPT_DIR"
cd "$SCRIPT_DIR" || exit 2
. "$SCRIPT_DIR/tools/cflags.sh"
. "$SCRIPT_DIR/tools/pch.sh"
. "$SCRIPT_DIR/tools/unchecked.sh"

BLITZC="$SCRIPT_DIR/build/blitzc"
[ -f "$SCRIPT_DIR/build/blitzc.exe" ] && [ ! -f "$BLITZC" ] && BLITZC="$SCRIPT_DIR/build/blitzc.exe"

red()    { echo -e "\033[31m$*\033[0m"; }
green()  { echo -e "\033[32m$*\033[0m"; }

T="$(mktemp -d "${TMPDIR:-/tmp}/blitz_i32_target.XXXXXX")"
trap 'rm -rf "$T"' EXIT

# The 32-bit target's machine flags (FLOATS above).
I32="-m32 -msse2 -mfpmath=sse"

# ── Probe the 32-bit toolchain (gcc -m32 + 32-bit libc/libm + 32-bit exec). ──
printf '#include <stdint.h>\n#include <math.h>\nint main(void) { return (int)sqrt(4.0) - 2; }\n' > "$T/probe.c"
I32_MISSING=""
if ! gcc $I32 $BLZ_CSEM "$T/probe.c" -o "$T/probe32" -lm > "$T/probe.err" 2>&1; then # cflags: not Blitz-emitted C
    I32_MISSING="gcc -m32 (install gcc-multilib / 32-bit libc headers)"
elif ! "$T/probe32" > /dev/null 2>&1; then
    I32_MISSING="a kernel that can run 32-bit i386 binaries"
fi

if [ -n "$I32_MISSING" ]; then
    blz_unchecked "the 32-bit target (gcc -m32)" "$I32_MISSING"
fi

[ -x "$BLITZC" ] || { red "✗ build/blitzc is missing — run ./blitz.sh rebuild"; exit 1; }

if [ "${1:-}" = "--self-test" ]; then
    mkdir -p "$T/lib"
    cp "$SCRIPT_DIR"/lib/*.h "$T/lib/"
    printf '\ntypedef unsigned __int128 __blitz_selftest_u128;\n' >> "$T/lib/preamble.h"
    cfile="$SCRIPT_DIR/build/test_c/test_overflow_forms.c"
    if [ ! -f "$cfile" ]; then
        cfile="$T/test_overflow_forms.c"
        "$BLITZC" run "$SCRIPT_DIR/test/test_overflow_forms.blz" "$cfile" > /dev/null 2>&1 \
            || { red "✗ self-test: could not emit test_overflow_forms.c"; exit 1; }
    fi
    if gcc $I32 $BLZ_CSEM $BLZ_CSIZE -I "$T/lib" "$cfile" -o "$T/bad32" -O0 -lm -w > "$T/bad32.err" 2>&1; then
        red "✗ self-test: gcc -m32 accepted a preamble with __int128"
        exit 1
    fi
    if ! grep -qF "__int128" "$T/bad32.err"; then
        red "✗ self-test: gcc -m32 failed, but did not name __int128:"
        head -n 5 "$T/bad32.err" | sed 's/^/    /'
        exit 1
    fi
    echo "self-test: gcc -m32 -fwrapv rejects a reintroduced __int128 ✓"
    SELF_TEST=1
fi

. "$SCRIPT_DIR/tools/fanout.sh"   # the width: jobs lowered to what memory holds
JOBS="$(blz_fanout_jobs)"
mkdir -p "$T/c" "$T/bin32" "$T/res"

# Seed the -m32 precompiled runtime header once before parallel workers start.
printf 'fn main()\nend\n' > "$T/pch_seed.blz"
if "$BLITZC" run "$T/pch_seed.blz" "$T/pch_seed.c" > /dev/null 2>&1; then
    # DEBT(pch-same-i32): no record says that gcc -m32 writes the same object behind
    # a precompiled header; tools/pch_same.py does not ask, and the check is not told.
    BLZ_PCH_USED= BLZ_PCH_UNITS= blz_pch_args gcc "$SCRIPT_DIR/lib" "$SCRIPT_DIR/build" "$T/pch_seed.c" $I32 $BLZ_CSEM $BLZ_CSIZE -O0 $BLZ_CRETIRE > /dev/null
fi

check_one_test() {
    local f="$1"
    [ -f "$f" ] || return 0
    local base name cfile bin32 pch
    base="$(basename "$f")"
    name="${base%.blz}"
    case "$f" in
        */main_programs/*)
            cfile="$T/c/main_$name.c"
            if ! "$BLITZC" run "$f" "$cfile" > "$T/res/main_$name.c_err" 2>&1; then
                echo "blitzc failed on $f:" > "$T/res/main_$name.fail"
                head -n 5 "$T/res/main_$name.c_err" >> "$T/res/main_$name.fail"
                return 0
            fi
            bin32="$T/bin32/main_$name"
            pch=$(BLZ_PCH_USED= BLZ_PCH_UNITS= blz_pch_args gcc "$SCRIPT_DIR/lib" "$SCRIPT_DIR/build" "$cfile" $I32 $BLZ_CSEM $BLZ_CSIZE -O0 $BLZ_CRETIRE)
            if ! gcc $I32 $BLZ_CSEM $BLZ_CSIZE $pch -I "$SCRIPT_DIR/lib" "$cfile" -o "$bin32" -O0 $BLZ_CRETIRE -pipe -lm $(blz_extern_libs "$cfile") -w > "$T/res/main_$name.err" 2>&1; then
                echo "gcc -m32 failed on $f:" > "$T/res/main_$name.fail"
                head -n 8 "$T/res/main_$name.err" >> "$T/res/main_$name.fail"
                return 0
            fi
            : > "$T/res/main_$name.compiled"
            return 0
            ;;
    esac

    cfile="$SCRIPT_DIR/build/test_c/$name.c"
    if [ ! -f "$cfile" ] || [ "$f" -nt "$cfile" ]; then
        cfile="$T/c/$name.c"
        if ! "$BLITZC" run "$f" "$cfile" > "$T/res/$name.c_err" 2>&1; then
            echo "blitzc failed on $f:" > "$T/res/$name.fail"
            head -n 5 "$T/res/$name.c_err" >> "$T/res/$name.fail"
            return 0
        fi
    fi

    bin32="$T/bin32/$name"
    pch=$(BLZ_PCH_USED= BLZ_PCH_UNITS= blz_pch_args gcc "$SCRIPT_DIR/lib" "$SCRIPT_DIR/build" "$cfile" $I32 $BLZ_CSEM $BLZ_CSIZE -O0 $BLZ_CRETIRE)
    if ! gcc $I32 $BLZ_CSEM $BLZ_CSIZE $pch -I "$SCRIPT_DIR/lib" "$cfile" -o "$bin32" -O0 $BLZ_CRETIRE -pipe -lm $(blz_extern_libs "$cfile") -w > "$T/res/$name.err" 2>&1; then
        echo "gcc -m32 failed on test/$base:" > "$T/res/$name.fail"
        head -n 8 "$T/res/$name.err" >> "$T/res/$name.fail"
        return 0
    fi
    : > "$T/res/$name.compiled"

    local s32="$T/s32_$name" out32 rc32=0
    mkdir -p "$s32"
    out32=$(TMPDIR="$s32" "$bin32" 2>&1) || rc32=$?
    rm -rf "$s32"
    if [ "$rc32" -ne 0 ]; then
        {
            echo "test/$base fails under gcc -m32 (exit $rc32); it passes on x86-64:"
            grep -E 'FAILED|stopped|error' <<< "$out32" | head -n 12 || true
        } > "$T/res/$name.fail"
        return 0
    fi
    : > "$T/res/$name.ran"
}
export -f check_one_test blz_extern_libs
export SCRIPT_DIR BLITZC T BLZ_CSEM BLZ_CSIZE

if [ -n "${SELF_TEST:-}" ]; then
    # A test that passes on x86-64 and fails on a 32-bit target must be
    # reported: one that pins a pointer's size to 8.
    printf 'test "a pointer is eight bytes"\n    assertEq(sizeof(*u8), 8)?\nend\n' > "$T/test_i32_selftest.blz"
    check_one_test "$T/test_i32_selftest.blz"
    if [ ! -f "$T/res/test_i32_selftest.fail" ] || ! grep -qF "fails under gcc -m32" "$T/res/test_i32_selftest.fail"; then
        red "✗ self-test: a test that fails under gcc -m32 was not reported"
        exit 1
    fi
    echo "self-test: a test that fails only under gcc -m32 is reported ✓"
    exit 0
fi

{
    printf '%s\0' "$SCRIPT_DIR"/test/test_*.blz
    for mp in "$SCRIPT_DIR"/test/main_programs/*.blz; do
        case "$mp" in *_bad.blz) continue ;; esac
        printf '%s\0' "$mp"
    done
} | xargs -0 -n 1 -P "$JOBS" bash -c 'check_one_test "$1"' _

N_COMPILED=$(find "$T/res" -name '*.compiled' | wc -l)
N_RAN=$(find "$T/res" -name '*.ran' | wc -l)
N_FAIL=$(find "$T/res" -name '*.fail' | wc -l)

if [ "$N_FAIL" -gt 0 ]; then
    red "✗ $N_FAIL program(s) in test/ failed the 32-bit target check (gcc -m32 -fwrapv):"
    for ff in "$T/res"/*.fail; do
        [ -f "$ff" ] || continue
        sed 's/^/    /' "$ff"
    done
    exit 1
fi

N_TESTS=$(find "$SCRIPT_DIR/test" -maxdepth 1 -name 'test_*.blz' | wc -l)
if [ "$N_COMPILED" -lt "$N_TESTS" ] || [ "$N_RAN" -ne "$N_TESTS" ]; then
    red "✗ 32-bit target check compiled $N_COMPILED programs and ran $N_RAN of the $N_TESTS test/test_*.blz — every one must run"
    exit 1
fi

green "✅ i32 target (gcc -m32 -fwrapv): $N_COMPILED test/ programs compiled and linked; every one of the $N_RAN test/test_*.blz passed there."
