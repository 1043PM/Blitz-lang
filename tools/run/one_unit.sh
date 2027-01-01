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
# (The flags of every compile of emitted C are among <flags> too, for the header above. Here they are this script's own to give, whoever calls it.)
line=("$cc" $BLZ_CSEM $BLZ_CSIZE -I "$home/lib" "$src" -o "$out" "$@")
# What the C asks about the program's bindings is asked beside it, and without a yes there is no program (tools/cflags.sh).
# shellcheck source=tools/cflags.sh
. "$home/tools/cflags.sh"
blz_extern_asks "$pch" "$cc" "$src" $BLZ_CSEM $BLZ_CSIZE -I "$home/lib" "${flags[@]}"
[ -z "$pch" ] || line=(blz_pch_compile "$pch" "${line[@]}")
rc=0 said=""
# Where the compile's warnings are reported too (`--json`, no `-w`), what is told of a binding goes before those of the call of it.
if [ -n "$BLZ_ASKING" ] && [[ " $* " != *" -w "* ]]; then said=$("${line[@]}" 2>&1) || rc=$?; else "${line[@]}" || rc=$?; fi
blz_extern_answered $rc || { rm -f -- "$out"; [ $rc != 0 ] || rc=1; }
[ -z "$said" ] || printf '%s\n' "$said" >&2
exit $rc
