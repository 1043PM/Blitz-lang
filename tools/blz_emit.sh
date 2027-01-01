# shellcheck shell=bash
# blz_emit — how a script gets C from the compiler that it is about to link.
#
#   blz_emit <out.c> <command...>      runs: <command...> <fresh path>
#
# THE RULE: nothing links or runs C that the current invocation did not
# produce. <command...> is the compiler call with its OUTPUT PATH LEFT OFF
# (`"$BLITZC" run prog.blz`, `timeout 60 "$BLITZC" run src/main.blz`); the
# helper appends a fresh sibling of <out.c> and moves the result onto <out.c>
# only when the command exits 0 AND wrote a non-empty file. On any failure
# <out.c> is left exactly as it was, the status is non-zero, and the caller
# stops before gcc.
#
# WHY. Linking a fixed path the compiler was merely ASKED to write is what made
# `blz run B.blz --trace=machine` run the previous program: the misspelled flag
# was taken as the output path, the compiler wrote the C there and exited 0, and
# gcc linked the build/user_output.c an earlier run had left behind — the wrong
# program, exit 0, no diagnostic. The compiler now rejects that argument; this is
# the other half, so a compiler that exits 0 without writing — for whatever
# reason, including one nobody has found yet — cannot hand gcc a stale file.
#
# WHY A FRESH PATH, NOT `rm` FIRST. Removing <out.c> before compiling gives the
# same guarantee for a scratch file, but build/output.c is also what `blz
# recover` relinks from, and a self-compile that fails must not take the last
# good emission with it. A fresh path serves both: the old file survives a
# failure, and a partial write from a compiler that died mid-emission never
# replaces it either.
#
# blz_emit_lost <why> says that the compiler wrote nothing. A script that answers
# in JSON defines its own after it reads this file, as blitz.sh does.
blz_emit_lost() { echo "$1" >&2; }

blz_emit() {
    local out="$1"; shift
    local tmp="$out.emit.${BASHPID:-$$}"
    local rc=0
    rm -f "$tmp"
    "$@" "$tmp" || rc=$?
    if [ "$rc" -ne 0 ]; then
        rm -f "$tmp"
        return "$rc"
    fi
    if [ ! -s "$tmp" ]; then
        rm -f "$tmp"
        blz_emit_lost "blitz: the compiler exited 0 but wrote no C — refusing to use $out"
        return 1
    fi
    mv -f "$tmp" "$out"
}
