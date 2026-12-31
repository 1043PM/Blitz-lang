#!/usr/bin/env bash
# The stop chain on a platform the suite does not run on, judged: each program
# of tools/cross/chain/ that ran there against its `.want` lines.
#
#   tools/cross/chain_check.sh <platform> <dir> <name>...
#
# <dir>/<name>.rc is the program's exit status and <dir>/<name>.err its stderr
# with the driver's lines after it (blz_stop_chain, tools/stop_chain.sh). The
# stderr must be exactly the `.want` lines: a line `~<ERE>` matches that
# expression (a recursion's count is the stack's), a line `~?<ERE>` matches it
# or is absent (a mutual recursion's odd frame, where the stack ran out), any
# other line is itself.
# The status is the one the platform ends that stop with, read off the
# report's first line: a null dereference and a stack overflow end the
# process as the fault does — the signal on POSIX (SIGSEGV: 139), the
# exception's code on Windows (its low byte: EXCEPTION_ACCESS_VIOLATION 5,
# EXCEPTION_STACK_OVERFLOW 253) — and every stop the runtime reports itself
# exits 1. <platform> is posix, macos or windows. macOS ends a refused access
# to a mapped page (a thread's guard page) with SIGBUS (138) and one to an
# unmapped address with SIGSEGV, so a stack overflow there is either — the
# runtime re-raises whichever signal it was given.
#
# A program named here that left no status — it did not build, or did not run
# — fails: a check that judged nothing is not a pass.
#
# Prints `ok: <name>: <first line>` or `FAIL: <name>: …` per program and exits
# 1 when any failed. Bash 3.2 (macOS's own) runs it.
set -u
CASES="$(cd "$(dirname "$0")" && pwd)/chain"
platform="$1" dir="$2"
shift 2
[ $# -gt 0 ] || { echo "FAIL: no program to judge"; exit 1; }
failed=0
for name in "$@"; do
    want="$CASES/$name.want"
    first=$(head -n 1 "$want")
    case "$first" in
        "null dereference"*) kind=fault ;;
        "~^stack overflow"*) kind=overflow ;;
        *) kind=exit ;;
    esac
    case "$platform:$kind" in
        *:exit) status=1 ;;
        windows:fault) status=5 ;;
        windows:overflow) status=253 ;;
        macos:overflow) status="139 138" ;;
        posix:*|macos:*) status=139 ;;
        *) echo "chain_check: unknown platform '$platform' (posix, macos, windows)" >&2; exit 2 ;;
    esac
    rc=$(cat "$dir/$name.rc" 2>/dev/null || echo none)
    why="exit status $rc, expected $status"
    for st in $status; do [ "$rc" = "$st" ] && why=""; done
    ng=$(grep -c '' "$dir/$name.err" 2>/dev/null || echo 0)
    i=1
    while [ -z "$why" ] && IFS= read -r w; do
        g=$(sed -n "${i}p" "$dir/$name.err")
        opt=0
        case "$w" in
            "~?"*) opt=1; re="${w#\~?}" ;;
            "~"*) re="${w#\~}" ;;
            *) re="" ;;
        esac
        if [ -n "$re" ]; then
            ok=1; { [ "$i" -le "$ng" ] && grep -qE -- "$re" <<< "$g"; } || ok=0
            shown="/$re/"
        else
            ok=1; { [ "$i" -le "$ng" ] && [ "$g" = "$w" ]; } || ok=0
            shown="'$w'"
        fi
        if [ "$ok" = 1 ]; then i=$((i + 1))
        elif [ "$opt" = 0 ]; then why="line $i is not $shown"
        fi
    done < "$want"
    [ -n "$why" ] || [ "$i" -gt "$ng" ] || why="line $i and after are more than the report"
    if [ -z "$why" ]; then
        echo "ok: $name: $(head -n 1 "$dir/$name.err")"
    else
        echo "FAIL: $name: $why"
        sed 's/^/    | /' "$dir/$name.err" 2>/dev/null
        failed=1
    fi
done
exit $failed
