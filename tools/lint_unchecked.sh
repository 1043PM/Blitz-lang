#!/usr/bin/env bash
#
# NO CHECK LEAVES EARLY WITH A 0 WITHOUT SAYING THAT IT DID NOT LOOK.
#
# WHY. A test that meets a machine it cannot run on, and a gate whose tool is
# missing, used to print a line and `exit 0`: the suite said "pass" and `blz
# check` was green over a target nobody had compiled for. tools/unchecked.sh
# holds what they do instead, and this holds them to it.
#
# WHAT.
#   (1) In test/api_test_*.sh an `exit 0`, an `exec true` or a message and a bare
#       `exit`, inside a condition or a block, is a test that ends before its end.
#       It must stand on the line of a call of tools/unchecked.sh, or right under
#       one. A test's last line is its end, and text in a here-document is another
#       program's.
#   (2) In those tests, tools/*.sh, tools/*.py and blitz.sh no line prints that
#       something was skipped, or NOT checked, read, run or measured here:
#       tools/unchecked.sh prints it, or the line names its DEBT.
#
# WHAT IT DOESN'T SEE. It reads lines and no shell. Unseen, where the line has none
# of those words: an end by a status in a variable, a function's `return`, a trap, or
# `printf …; exit` (awk writes that too); and an `if` that leaves a part of the check
# out and goes on, silently or with an `echo` in other words. It refuses an `exit 0` of
# awk or of a subshell on a line of its own, which is written `exit` in the one and as
# the last status in the other.
#
# Usage: tools/lint_unchecked.sh [--self-test] [repo-root]
set -uo pipefail

scan() {    # scan <root>: what breaks the rule, a line each
    find "$1/test" "$1/tools" "$1/blitz.sh" -maxdepth 1 \( -path '*/test/api_test_*.sh' -o -path '*/tools/*.sh' -o -path '*/tools/*.py' -o -name blitz.sh \) \
        ! -name unchecked.sh ! -name lint_unchecked.sh -print0 | sort -z | xargs -0 awk \
'function flush(   i, j, w, l, t, rest, from, told, last, body) {
    for (last = n; last > 0 && L[last] ~ /^[ \t]*$/; last--);
    told = -9
    for (i = 1; i <= n; i++) {
        l = L[i]
        if (l ~ /^[ \t]*#/) continue
        if (l ~ /blz_(part_)?(not_here|unchecked) /) told = i
        else if (says(l)) print F ":" i ": " l
        else if (test && i < last && i - told > 1 && (l ~ ZERO || l ~ SAYS || (l ~ /^[ \t]+exit[ \t]*$/ && L[i - 1] ~ /^[ \t]*echo[ \t]/)))
            print F ":" i ": " l
        # A here-document ends at a line that is its word alone; `x << WORD` with no such line is a shift.
        rest = l; from = i
        while (match(rest, /<<-?[ \t]*["\047\\]?[A-Za-z_][A-Za-z_0-9]*/)) {
            w = substr(rest, RSTART, RLENGTH); body = RSTART > 1 && substr(rest, RSTART - 1, 1) == "<"
            rest = substr(rest, RSTART + RLENGTH)
            if (body) continue
            sub(/^<<-?[ \t]*["\047\\]?/, "", w)
            for (j = from + 1; j <= n; j++) { t = L[j]; sub(/^\t+/, "", t); if (t == w) { from = j; break } }
        }
        i = from
    }
    n = 0
}
# Whether a line prints that something was skipped. A count of them (`%d skipped`) is no skip,
# and one that names its DEBT is written down in docs/ai/ROADMAP.md.
function says(l) { return l ~ WORDS && l !~ /DEBT\(|%d skipped/ }
BEGIN {
    WORDS = "(echo|printf|yellow|note|print)[ (][^#]*([^A-Za-z_]SKIP(PED)?[^A-Za-z_]|[ ]skipped[^A-Za-z_]|NOT (checked|read|run|measured) here)"
    AT = "(^[ \t]+|[;{&|][ \t]*|(then|else|do)[ \t]+)"
    ZERO = AT "(exit [\"\047]?0[\"\047]?|exec true|exec :)[ \t]*(;|\\}|#|$)"
    SAYS = "echo[ \t][^;]*;[ \t]*exit[ \t]*(;|\\}|$)"
}
FNR == 1 { if (n) flush(); F = FILENAME; test = F ~ /\/test\/api_test_[^\/]*$/ }
{ L[++n] = $0 }
END { flush() }'
}

if [ "${1:-}" = "--self-test" ]; then
    T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
    mkdir -p "$T/test" "$T/tools"; : > "$T/blitz.sh"
    cat > "$T/test/api_test_good.sh" <<'EOF'
[ -x /x ] || blz_not_here "a" "b"
if ! x; then
    blz_part_not_here "a part" "b"
    exit 0
fi
cat > stub <<'EOS'
if true; then exit 0; fi
EOS
n=$((3 << LINKS))
echo done
if y; then
    exit 0
fi
EOF
    sed -i '$d' "$T/test/api_test_good.sh"      # its last line is the indented `exit 0`
    printf '%s\n' 'blz_unchecked "a" "b"' 'printf "%d skipped" 3' > "$T/tools/good.sh"
    echo 'print(f"{x} is NOT checked here (DEBT(a-slug))")' > "$T/tools/good.py"
    [ -z "$(scan "$T")" ] || { echo "✗ lint_unchecked self-test: what follows the rule was reported:"; scan "$T"; exit 1; }
    n=0
    once() {    # once <file> <text>
        printf '%s\necho end\n' "$2" > "$T/$1"
        [ "$(scan "$T" | wc -l)" -eq 1 ] || { echo "✗ lint_unchecked self-test: not reported once in $1: $2"; exit 1; }
        rm "$T/$1"
        n=$((n + 1))
    }
    for bad in 'command -v x || { echo "SKIP: no x"; exit 0; }' $'if ! x; then\n    exit 0\nfi' '    *) echo "note: not here"; exit 0 ;;' 'if ! x; then exit 0; fi' 'x || exit 0' \
        $'n=$((3 << LINKS))\nx || exit 0' $'awk "{ a = x << c }"\nx || exit 0' $'cat <<A <<B\na\nA\nx || exit 0\nB\ny || exit 0' \
        'x || { echo "no x"; exit; }' $'if ! x; then\n    echo "no x"\n    exit\nfi' 'x || exec true' 'x || exit "0"' 'x || { echo "x was skipped"; exit "$rc"; }' 'x || { echo "SKIP: no x"; return 0; }'; do
        once test/api_test_bad.sh "$bad"
    done
    for bad in 'echo "SKIPPED: no x"' 'yellow "x was NOT checked here"' 'echo "SKIP x: no clang"; exit 0' 'echo "x skipped - no y"'; do
        once tools/bad.sh "$bad"
    done
    once tools/bad.py 'print("the states are NOT checked here")'
    echo "✓ lint_unchecked self-test: $n ways to pass without looking are reported, and what says so is not"
    exit 0
fi

ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
[ "$(find "$ROOT/test" -name 'api_test_*.sh' | wc -l)" -ge 100 ] || { echo "✗ lint_unchecked: $ROOT/test has hardly any api_test_*.sh — the discovery broke." >&2; exit 1; }
BAD=$(scan "$ROOT") || { echo "✗ lint_unchecked: the scan failed" >&2; exit 1; }
if [ -n "$BAD" ]; then
    echo "✗ a check ends with a 0 and did not look. Say it with a call of tools/unchecked.sh:"
    printf '%s\n' "$BAD" | sed "s|^$ROOT/|    |"
    exit 1
fi
echo "✓ every check that cannot look here says so with a status of its own"
