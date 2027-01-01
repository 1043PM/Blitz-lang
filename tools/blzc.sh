#!/usr/bin/env bash
# own tree: the caller says which, since a caller may compile another tree with it; where nobody does, this one (below).
# tools/blzc.sh [--c-only] <blitzc> <args...> — run the compiler binary <blitzc> with
# <args...>, under the reading of `unkept(...)` the file it is handed needs.
#
# THE ONE PLACE THAT KNOWS HOW THE COMPILER'S OWN SOURCE IS COMPILED. A kept
# arena handle in a holder is judged for every program (#907), with the word or
# without it. The compiler's own source frees four scratch arenas whose holders
# carry the scratch's handle beside the caller's values, which the lifetime
# model reads as one place and cannot tell from a keep; until it
# reads them apart, a file of the compiler's source is compiled under
# the widened reading, in which the word answers for a kept handle too
# (LcUnkept_reading in src/lc_unkept.blz,
# DEBT(unkept-handles-self-compile)). Every tool that compiles a file of the
# compiler's source does it through this script; one that does not gets L015 on
# the compiler, by name, never a silent pass.
#
# WHAT A FILE OF THE COMPILER'S SOURCE IS. The compiler's own rule
# (LcUnkept_compiler_source in src/lc_unkept.blz), asked here the same way: a
# `.blz` argument directly in `<R>/src/`, beside `<R>/src/lc_unkept.blz`,
# where `<R>/std` is the std/ this compile reads its prelude from,
# `$BLITZ_HOME/std` (Parser_std_dir). Where the variable is unset it is the tree
# that this script belongs to: a compiler that lies elsewhere would find no
# library, or another one. A user project's `src/` is never that tree's, whatever
# files sit beside it. The compiler
# refuses the variable (E_UNKEPT_READING) for any program this test would not
# pass, so a test wider than the compiler's fails loudly, never silently.
#
# WHY A VARIABLE, SET FOR THIS ONE COMMAND. A compiler that predates the reading
# refuses a flag it does not know (E_UNKNOWN_FLAG) and ignores a variable, so
# every caller can hand any compiler — a checkpoint, master's, the head's — the
# same command, and an older one compiles the source under its own rules.
# `BLITZ_UNKEPT_HANDLES=1` is set in the environment of the one process exec'd
# here, never exported by blitz.sh or a caller: a user program compiled through
# `blz` never sees it, and one compiled with it set by hand is refused. Where
# the reading is on, the compile says so on stderr, `blz verify`'s verdict and
# the certificate's guarantee name it, and `blz cert` lists it under
# `not_checked`.
#
# --c-only, BEFORE THE COMPILER: the caller reads the C, or whether the compile
# ends, and not the verdict. The lifetime model is left out: every code it
# reports is named in BLITZ_ABLATE (src/lc_told.blz), and it does not run. It
# emits nothing, so the C is the same, and it is 31 of the 34 CPU seconds of the
# compiler's own compile (2026-12-26). Never for a compile whose acceptance
# counts: with it, a use-after-free in the source is not reported. This is the
# one place that names those codes. (`quiet`: the compiler says on stderr what a
# list keeps from being told, and the caller has said so already.)
set -uo pipefail

if [ "${1:-}" = --c-only ]; then export BLITZ_ABLATE=quiet,L015,L018,L021; shift; fi
[ $# -ge 1 ] || { echo "usage: tools/blzc.sh [--c-only] <blitzc> <args...>" >&2; exit 2; }
bin=$1; shift
[ -n "${BLITZ_HOME:-}" ] || { BLITZ_HOME=$(cd "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P) || exit 2; export BLITZ_HOME; }

# Is <path> a file of the compiler's source: <R>/src/<file>.blz, beside
# <R>/src/lc_unkept.blz, with <R>/std the std/ the compile reads?
compiler_source() {
    local p=$1 d std
    case "$p" in *.blz) ;; *) return 1 ;; esac
    [ -f "$p" ] || return 1
    d=$(cd "$(dirname -- "$p")" 2>/dev/null && pwd -P) || return 1
    [ "$(basename -- "$d")" = "src" ] && [ -f "$d/lc_unkept.blz" ] || return 1
    std=$(cd "$BLITZ_HOME/std" 2>/dev/null && pwd -P) || return 1
    [ "$(dirname -- "$d")" = "$(dirname -- "$std")" ]
}

for a in "$@"; do
    if compiler_source "$a"; then
        exec env BLITZ_UNKEPT_HANDLES=1 "$bin" "$@"
    fi
done
exec "$bin" "$@"
