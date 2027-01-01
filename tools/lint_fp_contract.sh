#!/usr/bin/env bash
#
# A FLOAT PROGRAM PRINTS THE SAME BITS IN EVERY BUILD (#754).
#
# Blitz rounds `a * b + c` twice, once per operation. A C compiler may instead
# fuse the two into one fused multiply-add, rounded once, and gcc's GNU C
# default (-ffp-contract=fast) does so wherever the target has the instruction,
# only when it optimizes. Before -ffp-contract=off joined BLZ_CSEM
# (tools/cflags.sh), n_body printed different energies and mandelbrot a
# different iteration count at -O3 -march=x86-64-v3 than under `blz run`. A
# fused multiply-add is now asked for by name, `x.fma(y, z)`.
#
# THE CHECK. tools/fp_contract_kernels.blz (n-body and mandelbrot kernels, every
# float printed to 20 decimals) is built with "$BLZ_CSEM" at -O0 and -O3, for
# the x86-64 baseline and for an FMA target (x86-64-v3; an arm64 host's own
# baseline has FMA), and every build must print one output.
#
# NON-VACUITY. A build for the FMA target at -O3 with -ffp-contract=fast after
# the semantic flags (the last one wins) must print a DIFFERENT output: that is
# the build the flag exists to prevent, so a fixture or a compiler that no
# longer fuses would make this check prove nothing, and it fails instead.
#
# WHERE IT CANNOT RUN. The FMA builds need a CPU with FMA and a gcc that
# targets it. Without them, the baseline builds are still checked, and
# what was not is said and kept (tools/unchecked.sh).
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO" || exit 1
. "$REPO/tools/cflags.sh"
. "$REPO/tools/unchecked.sh"
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"

red()    { echo -e "\033[31m$*\033[0m"; }
green()  { echo -e "\033[32m$*\033[0m"; }

WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
KERNELS="$REPO/tools/fp_contract_kernels.blz"

if ! "$BLITZC" run "$KERNELS" "$WORK/k.c" > "$WORK/blitzc.log" 2>&1; then
    cat "$WORK/blitzc.log" >&2
    red "✗ fp contraction: tools/fp_contract_kernels.blz does not compile"
    exit 1
fi

# build <name> <flag...>: one binary of the kernels, then its output.
build() {
    local name="$1"; shift
    # shellcheck disable=SC2086
    if ! gcc $BLZ_CSEM "$@" $BLZ_CSIZE -I "$REPO/lib" "$WORK/k.c" -o "$WORK/$name" -lm -w 2> "$WORK/$name.gcc"; then
        cat "$WORK/$name.gcc" >&2
        red "✗ fp contraction: the $name build of the kernels does not compile"
        exit 1
    fi
    if ! "$WORK/$name" > "$WORK/$name.out" 2>&1; then
        cat "$WORK/$name.out" >&2
        red "✗ fp contraction: the $name build of the kernels does not run"
        exit 1
    fi
}

# The FMA target this host can build AND run: x86-64-v3 on an x86-64 CPU with
# FMA, the native baseline on arm64 (FMA is part of the base ISA).
FMA_FLAGS=() FMA_NAME="" SKIP=""
case "$(uname -m)" in
    x86_64)
        if ! grep -qw fma /proc/cpuinfo 2>/dev/null; then
            SKIP="this CPU has no FMA instruction"
        elif ! echo 'int main(void){return 0;}' | gcc -march=x86-64-v3 -x c - -o "$WORK/probe" 2>/dev/null; then  # cflags: not Blitz-emitted C (a -march probe)
            SKIP="gcc does not target -march=x86-64-v3"
        else
            FMA_FLAGS=(-march=x86-64-v3) FMA_NAME="x86-64-v3"
        fi ;;
    aarch64|arm64) FMA_NAME="arm64" ;;
    *) SKIP="no FMA target is known for $(uname -m)" ;;
esac

BUILDS=(O0 O3)
build O0 -O0
build O3 -O3
if [ -z "$SKIP" ]; then
    build O0-fma -O0 "${FMA_FLAGS[@]}"
    build O3-fma -O3 "${FMA_FLAGS[@]}"
    build O3-fma-fused -O3 "${FMA_FLAGS[@]}" -ffp-contract=fast
    BUILDS+=(O0-fma O3-fma)
fi

fail=0
for b in "${BUILDS[@]}"; do
    if ! cmp -s "$WORK/O0.out" "$WORK/$b.out"; then
        red "✗ fp contraction: the $b build prints other bits than the -O0 build:"
        diff "$WORK/O0.out" "$WORK/$b.out" | sed 's/^/    /' >&2
        fail=1
    fi
done
if [ -z "$SKIP" ] && cmp -s "$WORK/O0.out" "$WORK/O3-fma-fused.out"; then
    red "✗ fp contraction: a -ffp-contract=fast build for $FMA_NAME prints the same bits as the -O0 one."
    red "  The kernels no longer show a fused build, so this check proves nothing: make them sensitive again."
    fail=1
fi
[ "$fail" -eq 0 ] || exit 1

if [ -n "$SKIP" ]; then
    blz_part_not_here "fp contraction in the FMA builds" "a CPU and a gcc with an FMA target: $SKIP"
    green "✅ fp contraction: the kernels print the same bits at -O0 and -O3."
else
    green "✅ fp contraction: the kernels print the same bits at -O0 and -O3, for the baseline and $FMA_NAME; a -ffp-contract=fast build prints other bits."
fi
exit 0
