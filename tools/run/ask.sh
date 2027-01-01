#!/usr/bin/env bash
#
# ask.sh <checkout> <made> <c compiler> <the bindings' unit> <flags>...
#
# For a build from units by build/blz_run: whether the C compiler takes the numbers of the program's
# bindings (blz_extern_ask in tools/cflags.sh). The file <made> is a yes. Anything else is said by the
# build of the one unit, which follows and asks for itself.
set -uo pipefail
home="$1" made="$2" cc="$3" src="$4"; shift 4
# shellcheck source=tools/cflags.sh
. "$home/tools/cflags.sh"
blz_extern_ask "" "$cc" "$src" "$@" > /dev/null || exit 1
echo yes > "$made"
