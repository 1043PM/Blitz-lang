#!/bin/sh
# PostToolUse hook of the Blitz plugin: after Claude writes or edits a `.blz`
# file, run `blz verify` on it — parse, typecheck, machines, lifetimes and
# contracts, no C compiler (tens of milliseconds on a program).
#
#   verifies     → exit 0 and print nothing: a hook that passes costs no context
#   does not     → exit 2 with the diagnostics on stderr, which Claude Code shows
#                  to Claude beside the edit that caused them
#   not a .blz file, a file that is gone, or no `blz` on PATH → exit 0, silent
#
# Input is the hook's JSON on stdin; the path is `tool_input.file_path`. It is
# read with sed so the hook needs nothing but a POSIX shell and `blz`. A path
# whose JSON escapes sed does not undo (a quote, a backslash, \uXXXX) names no
# file that exists, and the hook stays silent rather than verify a wrong file.
input=$(cat)
file=$(printf '%s' "$input" | tr -d '\n' \
    | sed -n 's/.*"file_path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
case "$file" in
    *.blz) ;;
    *) exit 0 ;;
esac
[ -f "$file" ] || exit 0
command -v blz > /dev/null 2>&1 || exit 0

out=$(blz verify "$file" 2>&1) && exit 0
esc=$(printf '\033')
{
    printf 'blz verify %s — the file you just edited does not compile or verify:\n' "$file"
    printf '%s\n' "$out" | sed "s/${esc}\[[0-9;]*m//g"
} >&2
exit 2
