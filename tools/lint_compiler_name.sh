#!/usr/bin/env bash
#
# THE COMPILER HAS ONE NAME — build/blitzc — and no tracked file says the old one (#2178).
#
# WHY. An old checkout may still hold a binary by the old name, and a script that asks for it runs a stale compiler
# without a word. A branch from before the change brings such lines in when it merges master, and git sees no conflict.
#
# WHAT. The old name in the text or in the name of a tracked file. Apart: recovery/, which tells how 0.7.0 is built,
# and in blitz.sh the function that renames an old checkout's compiler (blz_old_name) with the comment over it.
# The old name is read there, so this file does not hold it either; when that function goes, so does this lint.
#
# Usage: tools/lint_compiler_name.sh [<checkout>] | --self-test
# own tree: it reads names, and compiles nothing.
set -uo pipefail

lint() {    # <checkout>
    local root="$1" old hits
    old=$(sed -n 's/^BLZ_OLD_NAME=//p' "$root/blitz.sh")
    [ -n "$old" ] || { echo "✗ compiler name: blitz.sh has no BLZ_OLD_NAME line, which says what name is refused; if no old checkout is left to rename, remove this lint with it" >&2; return 1; }
    hits=$( { git -C "$root" grep -nIF -e "$old" -- . ':(exclude)recovery/' ':(exclude)blitz.sh'
              awk -v old="$old" '/^# ── The compiler was build\//{apart=1} !apart && index($0, old){print "blitz.sh:" FNR ":" $0} apart && /^}/{apart=0}' "$root/blitz.sh"
              git -C "$root" ls-files | grep -F -e "$old"; } | cut -c1-200)
    [ -z "$hits" ] && { echo "✓ compiler name: no tracked file says the old one"; return 0; }
    echo "✗ the compiler is build/blitzc, and these say $old:" >&2
    printf '%s\n' "$hits" | sed 's/^/    /' >&2
    echo "  Write blitzc. (A branch from before the change: #2178 has the program that does it.)" >&2
    return 1
}

self_test() (
    here=$(cd "$(dirname "$0")/.." && pwd)
    t=$(mktemp -d) || exit 1; trap 'rm -rf "$t"' EXIT
    old=$(sed -n 's/^BLZ_OLD_NAME=//p' "$here/blitz.sh"); bad=0
    git -C "$t" init -q; mkdir -p "$t/recovery" "$t/tools"
    fresh() { git -C "$t" rm -rqf --cached . 2>/dev/null; rm -rf "$t/tools/"* "$t/doc.md"; cp "$here/blitz.sh" "$t/"; echo "gcc -o build/$old" > "$t/recovery/README.md"; echo "build/blitzc" > "$t/doc.md"; }
    want() {    # <what> <0|1>
        local rc=0; git -C "$t" add -A; lint "$t" > "$t/.git/out" 2>&1 || rc=1
        [ "$rc" = "$2" ] || { echo "✗ compiler name self-test: $1"; cat "$t/.git/out"; bad=1; }
    }
    fresh;                                                          want "a clean tree is refused" 0
    fresh; echo "run build/$old" >> "$t/doc.md";                    want "the old name in a text passes" 1
    fresh; echo "BIN=\"\$D/$old.exe\"" > "$t/tools/x.sh";           want "the old name with .exe passes" 1
    fresh; echo x > "$t/tools/$old.sh";                             want "the old name as a file's name passes" 1
    fresh; echo "BLITZC=\"\$BUILD_DIR/$old\"" >> "$t/blitz.sh";     want "the old name in blitz.sh, outside its function, passes" 1
    fresh; sed -i '/^BLZ_OLD_NAME=/d' "$t/blitz.sh";                want "a blitz.sh that does not say the old name passes" 1
    [ "$bad" = 0 ] && echo "✓ compiler name self-test: 6 cases"
    exit "$bad"
)

case "${1:-}" in
    --self-test) self_test ;;
    *) lint "${1:-$(cd "$(dirname "$0")/.." && pwd)}" ;;
esac
