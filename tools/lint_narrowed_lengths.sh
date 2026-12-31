#!/usr/bin/env bash
#
# A LENGTH OF THE RUNTIME IS 64 BITS WIDE: no 64-bit value goes into a 32-bit one
# without a cast that says so (#2064).
#
# WHY. A buffer's size kept in an `int` is right in every test and wrong past 1 GiB,
# which no test of the suite can afford to reach. The type says it for nothing.
#
# WHAT. clang's own rule for it (-Wshorten-64-to-32; gcc has it only as a part of
# -Wconversion, which reports much else) on lib/'s headers, with the parts that a
# trace build adds. A value that fits by construction is cast where it is narrowed.
# It says nothing of a compound assignment (`n += fread(…)` into an int), which only
# gcc's -Wconversion tells, nor of a macro that nothing in lib/ expands.
#
# NON-VACUITY. --self-test: a count of fread in an `int` is reported, the same in an
# int64_t and one that is cast are not.
#
# Usage: tools/lint_narrowed_lengths.sh [--self-test]
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if ! command -v clang > /dev/null; then
    . "$REPO/tools/unchecked.sh"
    blz_unchecked "that no length of the runtime is narrowed to 32 bits" "clang"
fi
narrowed() {   # <flag...> : what stdin narrows, or why it does not compile
    clang -x c - -fsyntax-only -Wno-everything -Wshorten-64-to-32 -DBLITZ_UNCONTAINED -I "$REPO/lib" "$@" 2>&1 | grep -E '(warning|error):' || true   # cflags: not Blitz-emitted C (the runtime's headers, read and not built)
}
if [ "${1:-}" = "--self-test" ]; then
    said="$(narrowed << 'C'
#include <stdint.h>
#include <stdio.h>
void f(char* b, FILE* f) {
    int narrow = fread(b, 1, 4096, f);
    int64_t wide = (int64_t)fread(b, 1, 4096, f);
    int cast = (int)fread(b, 1, 100, f);
}
C
)"
    case "$said" in
        *$'\n'* | "") echo "✗ lint_narrowed_lengths --self-test: one place, and it said: ${said:-nothing}"; exit 1 ;;
        "<stdin>:4:"*) echo "✓ lint_narrowed_lengths --self-test: a count in an int is reported, one in an int64_t or cast is not"; exit 0 ;;
        *) echo "✗ lint_narrowed_lengths --self-test: $said"; exit 1 ;;
    esac
fi
said="$(narrowed <<< '#include "preamble.h"'; narrowed -DBLITZ_TRACE <<< '#include "preamble.h"')"
if [ -n "$said" ]; then
    echo "✗ a 64-bit value of the runtime goes into a 32-bit one:"
    sort -u <<< "$said" | sed 's/^/    /'
    echo "  A length, a size or a count is an int64_t from where it is read to where it is used."
    echo "  One that fits by construction is cast at that place, \`(int)n\`."
    exit 1
fi
echo "✓ no length of the runtime is narrowed to 32 bits"
