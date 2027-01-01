#!/usr/bin/env bash
# fanout-worker: heavy — compiles the compiler's whole source twice and links it once more as a `--checked` unit (the C compiler holds about 700 MB on it)
# The compiler itself, built as `blz run` builds a program: emitted `--checked`
# and linked with the tag runtime (lib/preamble.h, "Pointer tags"), so every
# pointer into an arena carries its page's generation and every dereference
# the compiler emits checks it. Built that way it must still be the compiler:
#   1. it compiles a small program to the C the release compiler emits;
#   2. it compiles its own source to the C the release compiler emits.
# The compiler is the largest Blitz program there is, and nearly every pointer
# in it points into an arena: its own compile makes about 1.4 thousand million
# checked dereferences through every form codegen emits for its own source.
# A form that reads through a pointer's word instead of its address faults
# here, and a check that is wrong stops here — on a program known to be right,
# since the release build compiles it on every `rebuild`. The tests of
# test/test_ptr_tags*.blz hold each form by a program written for it; this
# holds the forms nobody wrote a program for.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
# EVIDENCE(arch-self-hosted): the compiler compiles its own source, to the C the release compiler emits
# EVIDENCE(src-self-hosted): the compiler compiles its own source, to the C the release compiler emits
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
. "$REPO/tools/cflags.sh"
# The compiler `blz run` and `blz test` build with (blitz.sh exports it).
CC_EDIT="${BLZ_EDIT_CC:-gcc}"
. "$REPO/tools/unchecked.sh"
case "$(uname -s)/$(uname -m)" in
    Linux/x86_64|Linux/aarch64) ;;
    *) blz_not_here "api_test_checked_compiler.sh" "Linux on x86-64 or AArch64, and this is $(uname -s)/$(uname -m)" ;;
esac
if [ -z "${BLZ_CHECKED:-}" ]; then
    blz_not_here "api_test_checked_compiler.sh" "a build with pointer tags, and BLZ_PTR_TAGS is ${BLZ_PTR_TAGS:-empty}"
fi
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_checked_compiler.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -12 <<< "$2"; exit 1; }
cd "$REPO" || exit 1

# The checked compiler: the same two steps `blz run` takes for any program. The
# first is asked for its C: the release compiler's verdict on its own source is
# `release`'s, below, and the checked one's is its own compile, model included.
out="$("$REPO/tools/blzc.sh" --c-only "$BLITZC" run "$REPO/src/main.blz" "$TMP/checked.c" $BLZ_CHECKED 2>&1)" \
    || fail "the compiler did not emit its own source --checked" "$out"
# shellcheck disable=SC2086  # the flag sets are word lists
out="$("$CC_EDIT" $BLZ_CSEM $BLZ_CSIZE -I "$REPO/lib" "$TMP/checked.c" -o "$TMP/blitzc_checked" -O0 $BLZ_CRETIRE -pipe -lm -w 2>&1)" \
    || fail "the --checked unit of the compiler did not link" "$out"

# release <source> <out.c>: the release compiler's C. Its own source is a question
# that a rebuild asks more than once, in one way (tools/self_emit.sh).
. "$REPO/tools/self_emit.sh"
release() {
    if [ "$1" = "$REPO/src/main.blz" ]; then blz_self_emit "$BLITZC" "$2"; else "$REPO/tools/blzc.sh" "$BLITZC" run "$1" "$2"; fi
}

# same <key> <what> <source>: both compilers on one source; the C must be the same.
same() {
    local key="$1" what="$2" src="$3" rc=0 out
    out="$(release "$src" "$TMP/$key.release.c" 2>&1)" \
        || fail "the release compiler rejected $what" "$out"
    out="$("$REPO/tools/blzc.sh" "$TMP/blitzc_checked" run "$src" "$TMP/$key.checked.c" 2>&1)" || rc=$?
    [ "$rc" -eq 0 ] || fail "the checked compiler did not compile $what (exit $rc): a stop or a fault here is in a program the release build runs to the end" "$out"
    cmp -s "$TMP/$key.release.c" "$TMP/$key.checked.c" \
        || fail "the checked compiler emitted different C for $what than the release compiler" "$(diff "$TMP/$key.release.c" "$TMP/$key.checked.c" | head -12)"
}

printf 'fn main()\n    println(1)\nend\n' > "$TMP/hello.blz"
same hello "a one-line program" "$TMP/hello.blz"
same self "the compiler's own source" "$REPO/src/main.blz"
echo "ok: the compiler built --checked compiles a one-line program and its own source to the C the release compiler emits"
