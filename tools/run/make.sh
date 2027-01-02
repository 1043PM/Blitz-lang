#!/usr/bin/env bash
#
# build/blz_run from tools/run/blz_run.blz, with the compiler that build/ has.
#
# It is built with -DBLITZ_UNCONTAINED (the file says why at its head), and it is no
# program that `blz run` could build: it is what `blz run` runs.
#
# The C compiler is the most of it, so it is asked again only when what it would read is
# another: the C, the runtime, the flags or gcc itself. Installed by a rename, so a run
# that starts meanwhile has the one program or the other.
#
# On Linux only, where `Command` starts programs; elsewhere this makes nothing.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
[ "$(uname -s)" = Linux ] || exit 0
# shellcheck source=tools/cflags.sh
. tools/cflags.sh
export BLITZ_HOME="$PWD"
work="build/blz_run.$$"
trap 'rm -f "$work.c" "$work.new" "$work.key"' EXIT
tools/blzc.sh build/blitzc run tools/run/blz_run.blz "$work.c"
[ -s "$work.c" ] || { echo "blitz: the compiler wrote no C for tools/run/blz_run.blz" >&2; exit 1; }
{ gcc --version | sed -n 1p; echo "$BLZ_CSEM $BLZ_CSIZE"; sha256sum tools/run/make.sh tools/run/*.h lib/*.h; sha256sum < "$work.c"; } > "$work.key"
# The last line of the key that is kept is the program that was made: another at its place is made again.
made() { sha256sum < build/blz_run; }
if [ -x build/blz_run ] && { cat "$work.key"; made; } | cmp -s - build/blz_run.key; then exit 0; fi
# shellcheck disable=SC2086
gcc $BLZ_CSEM $BLZ_CSIZE -I lib "$work.c" -o "$work.new" -O1 -w -lm -DBLITZ_UNCONTAINED
# shellcheck disable=SC2086
blz_extern_ask "" gcc "$work.c" $BLZ_CSEM $BLZ_CSIZE -I lib -O1 -DBLITZ_UNCONTAINED >&2
mv -f "$work.new" build/blz_run
made >> "$work.key"
mv -f "$work.key" build/blz_run.key
