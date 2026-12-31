# Sourced, never executed: the C flags that are part of Blitz's SEMANTICS.
#
# BLZ_CWARN (blitz.sh) decides which C the build will ACCEPT. This decides what
# the accepted C MEANS, and it is a separate list because it is not negotiable
# per call site: a flag that changes the meaning of a program has to reach every
# compilation of emitted C, or the same Blitz program means two things.
#
#   -fwrapv  Signed integer overflow wraps (two's complement). Without it, C
#            makes signed overflow undefined behaviour and gcc exploits that at
#            EVERY level: `x + 1 > x` folds to true even at -O0, a hand-written
#            `a + b < a` overflow check is deleted, and `is y >= 0 after y = -y`
#            answered false under `blz run` and true under `blz run --release`
#            for the same input. A runtime `ensure` guard was deleted at -O1+.
#            Measured cost at -O3: <= 1.03x on every benchmark.
#
#   -ffp-contract=off  A float `a * b + c` is two operations, each rounded at
#            its type, in every build. GNU C's default is `fast`, so gcc fuses
#            the two into one fused multiply-add wherever the target has the
#            instruction (any -march with FMA, every arm64) and only when
#            optimizing; clang's default `on` fuses within an expression even
#            at -O0. The same program then printed different floats under
#            `blz run` and `--release` and on machines with and without FMA:
#            n_body's energies and mandelbrot's iteration count changed at
#            -O3 -march=x86-64-v3 (#754). A fused multiply-add is asked for
#            by name: `x.fma(y, z)` (std/math.blz). Measured cost: none on
#            x86-64 baseline builds (gcc emits no FMA there), 0-12% given up on
#            an FMA baseline at -O3.
#
# Every gcc invocation in the repo carries "$BLZ_CSEM"; tools/lint_cflags.sh
# fails `blz check` on one that does not. The compiler's own gate probe
# (src/graph.blz) spells the same flags as a Blitz const, and the lint also
# fails when the two copies disagree.
#
# EXPORTED, because the test suite compiles in parallel child shells (xargs ->
# bash -c) that see only the environment: an unexported flag list reached them
# empty, and the suite compiled every test WITHOUT -fwrapv while the launcher's
# own paths had it. test/test_int_wrap.blz is what caught that.
export BLZ_CSEM="-fwrapv -ffp-contract=off"

# BLZ_CSIZE decides what a linked binary CONTAINS, never what it means: each
# function and datum gets its own section, and the link drops every section
# nothing reaches. Every non-std file imports the prelude (std/error, std/io,
# std/string, std/vec, std/hashmap — R66), and codegen emits each of their functions
# as an external symbol, so without it a program carried the whole prelude
# whether it called it or not. Measured on a one-line `println("hi")` (gcc -O2,
# stripped): 80,608 B with the prelude, 14,512 B with these flags — the size of
# the same program with no std/ at all (60,120 B before this, 14,512 B with).
# Every LINK of emitted C in blitz.sh, bin/ and tools/ carries it
# (tools/lint_cflags.sh); a test harness that only needs a program to RUN may
# skip it.
export BLZ_CSIZE="-ffunction-sections -fdata-sections -Wl,--gc-sections"

# blz_extern_libs <file.c>: the `-l<lib>` flags a program's `@extern` bindings
# need (#35). The compiler states each library once in the emitted C as a
# `// blitz-link: <lib>` line (CodeGen_emit_externs); every LINK of a program's
# C appends what this prints, after `-lm`, so a binding links wherever the
# program is built — `blz run`, `blz test`, rosetta, doc snippets. Prints
# nothing for a program with none. A function, not a variable: the answer is
# the file's. EXPORTED for the same reason as the flags above: the suite's and
# contain_syscalls.sh's parallel workers are `bash -c` children, and an
# unexported function is "command not found" there — the `$(…)` expands to
# nothing, so a program that links a library failed to link in a worker and the
# worker skipped it in silence.
blz_extern_libs() {
    [ -f "$1" ] || return 0
    sed -n 's|^// blitz-link: \([A-Za-z0-9_.+-]*\)$|-l\1|p' "$1" | sort -u | tr '\n' ' '
}
export -f blz_extern_libs

# blz_lto_flags <cc>: the flags that make ONE compile+link of a whole emitted
# unit use every core, or nothing when <cc> cannot (an older clang reads
# `-flto=auto` as an error; a gcc without the LTO plugin fails the probe link).
#
# blitzc emits a program as one translation unit, and gcc optimizes one unit on
# one core. `-flto=auto` keeps the unit and the command as they are: the front
# end still reads the file once, and the optimizer then runs as parallel
# partitions with the whole program in view. Measured on the compiler's own
# build/output.c (172,000 lines, gcc 16.2, 12 threads): -O2 takes 52.4 s
# without it and 15.9 s with it, and the compiler it links self-compiles 3.6%
# faster (1.408 s against 1.460 s). The partitioning is gcc's, by program size:
# the binary is byte-identical under -flto=1, -flto=4 and -flto=auto, so it
# does not depend on the machine that linked it.
#
# It changes how long the link takes and how well gcc inlines, never what the
# program means — so it is the caller's choice per link (`blz rebuild` passes
# it for the compiler's -O2 binary), unlike BLZ_CSEM above.
blz_lto_flags() (
    local cc="${1:-gcc}" tmp rc=1
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/blz_lto.XXXXXX") || return 0
    trap 'rm -rf "$tmp"' EXIT
    printf 'int main(void) { return 0; }\n' > "$tmp/p.c"
    "$cc" $BLZ_CSEM $BLZ_CSIZE -O2 -flto=auto "$tmp/p.c" -o "$tmp/p" >/dev/null 2>&1 && rc=0
    rm -rf "$tmp"
    [ "$rc" -eq 0 ] && printf '%s' "-flto=auto"
    return 0
)
export -f blz_lto_flags

# What a build that CHECKS an `unkept` free adds: `blz run` without `--release`,
# `blz test`, and every gate that runs the suite's programs. With it the runtime
# retires the memory such a free frees, so a use of it afterwards stops the
# program (lib/preamble.h, "What an `unkept` free retires"). A release build
# does not carry it: there the free is the plain one and the claim is its
# author's alone (the compiler's own source alone may write it, E_UNKEPT). Not a semantic flag — it
# changes no program whose claims are true — so it is not part of BLZ_CSEM.
# The same build checks every dereference through an arena pointer against its
# page's generation (-DBLITZ_PTR_TAGS; lib/preamble.h, "Pointer tags").
# BLZ_PTR_TAGS=0 leaves it out, for measuring what it costs; BLZ_PTR_TAGS=count
# also counts the checks into the file BLITZ_PT_STATS names.
# The C that build links is the C the compiler emits for it: BLZ_CHECKED is the
# compiler flag that goes with BLZ_CRETIRE (`blitzc --checked`), and the two are
# set together here so no caller pairs one with the other's absence.
if [ "${BLZ_PTR_TAGS:-1}" = 1 ]; then
    export BLZ_CRETIRE="-DBLITZ_UNKEPT_RETIRE=1 -DBLITZ_PTR_TAGS=1"
    export BLZ_CHECKED="--checked"
elif [ "${BLZ_PTR_TAGS:-1}" = count ]; then
    export BLZ_CRETIRE="-DBLITZ_UNKEPT_RETIRE=1 -DBLITZ_PTR_TAGS=1 -DBLITZ_PT_COUNT=1"
    export BLZ_CHECKED="--checked"
else
    export BLZ_CRETIRE="-DBLITZ_UNKEPT_RETIRE=1"
    export BLZ_CHECKED=""
fi
