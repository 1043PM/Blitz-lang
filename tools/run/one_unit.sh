#!/usr/bin/env bash
#
# one_unit.sh <checkout> <c compiler> <program's C> <out> <flags>...
#
# The compile of a program as one unit, for build/blz_run: with the runtime's header precompiled
# (tools/pch.sh, which says when one may be used), the same one that `blitz.sh` keeps. A program built from
# units does not come here.
set -uo pipefail
home="$1" cc="$2" src="$3" out="$4"; shift 4
# shellcheck source=tools/pch.sh
. "$home/tools/pch.sh"
flags=(); for f in "$@"; do case "$f" in -l*|-w|-W*) ;; *) flags+=("$f") ;; esac; done
pch=$(BLZ_PCH_USED= BLZ_PCH_UNITS= blz_pch_args "$cc" "$home/lib" "$home/build" "$src" "${flags[@]}")
# Without warnings, the C's question about its bindings is asked first (blz_cc_program in tools/cflags.sh).
declare -F blz_cc_program > /dev/null || . "$home/tools/cflags.sh"
if [[ " $* " == *" -w "* ]]; then
    blz_cc_program "$pch" "$cc" "$src" "$out" $BLZ_CSEM $BLZ_CSIZE -I "$home/lib" "${flags[@]}"
    exit
fi
# (The flags of every compile of emitted C are among <flags> too, for the header above. Here they are this script's own to give, whoever calls it.)
line=("$cc" $BLZ_CSEM $BLZ_CSIZE -I "$home/lib" "$src" -o "$out" "$@")
if [ -z "$pch" ]; then blz_cc_told "${line[@]}"; else blz_cc_told blz_pch_compile "$pch" "${line[@]}"; fi
