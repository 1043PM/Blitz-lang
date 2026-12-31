#!/usr/bin/env bash
# lint_intrinsics.sh — an intrinsic's lowering names a std/ function only
# through the intrinsic table (src/intrinsics.blz).
#
# An intrinsic (`__key_hash`, `__deep_clone_into`, `assertEq`, …) is a call no
# `fn` declares: codegen lowers it itself. When a branch of that lowering calls
# into std/, the file that wrote the intrinsic depends on a std/ module that no
# name in it spells, so the typechecker can only require that module if it
# reads the callee from the same datum codegen emits it from — the table's
# `std_calls`. A literal naming a std/ function inside a lowering bypasses the
# table: it compiles and passes every test while the caller's import scope is
# never asked about it, which is the gap DEBT(intrinsic-std-lowering) recorded.
#
# The lowerings are found, not listed: every codegen function that dispatches
# on an intrinsic name the table declares (`.eq("<name>")` or `case "<name>"`). Each such
# function's string literals (comments stripped) are read for a `Name(` whose
# Name is a function std/ declares. Any hit fails.
#
# Usage: tools/lint_intrinsics.sh [repo-root]   (exit 1 on a violation)
set -euo pipefail
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
TABLE="$ROOT/src/intrinsics.blz"
if [ ! -f "$TABLE" ]; then
    echo "✗ $TABLE is missing — the intrinsic table is gone, not merely moved." >&2
    exit 1
fi

# The intrinsic names: the first literal of every row the table builds.
NAMES=$(awk '/^pub fn Intrinsic_table\(/,/^end[[:space:]]*$/' "$TABLE" \
        | sed -e 's|//.*||' | grep -oE 'Intrinsic_row\(arena, "[^"]+"' \
        | sed -E 's/.*"([^"]+)"$/\1/' | sort -u)
N=$(printf '%s\n' "$NAMES" | grep -c . || true)
if [ "$N" -lt 5 ]; then
    echo "✗ lint_intrinsics: the table extraction found only $N intrinsic name(s)." >&2
    echo "    Intrinsic_table carries seven; a broken extraction would check nothing, silently." >&2
    exit 1
fi

# Every function std/ declares.
STD_FNS=$(grep -hoE '^(pub )?(generic )?fn [A-Za-z_][A-Za-z0-9_]*' "$ROOT"/std/*.blz \
          | awk '{print $NF}' | sort -u)

# The codegen functions that dispatch on an intrinsic, as "file<TAB>fn".
LOWERINGS=$(for f in "$ROOT"/src/codegen*.blz "$ROOT"/src/cg_*.blz; do
    [ -f "$f" ] || continue
    awk -v names="$(printf '%s ' $NAMES)" -v file="$f" '
        BEGIN { n = split(names, a, " "); for (i = 1; i <= n; i++) want["\"" a[i] "\""] = 1 }
        /^(pub )?fn [A-Za-z_]/ { cur = $0; sub(/^(pub )?fn /, "", cur); sub(/\(.*/, "", cur) }
        {
            line = $0; sub(/\/\/.*/, "", line)
            # A dispatch on the name: `x.eq("__key_hash")` or a match arm `case "__key_hash"`.
            while (match(line, /(\.eq\(|case )"[^"]+"/)) {
                lit = substr(line, RSTART, RLENGTH); sub(/^[^"]*/, "", lit)
                if ((lit in want) && cur != "") print file "\t" cur
                line = substr(line, RSTART + RLENGTH)
            }
        }' "$f"
done | sort -u)

if [ -z "$LOWERINGS" ]; then
    echo "✗ lint_intrinsics: no codegen function dispatches on any intrinsic in the table." >&2
    echo "    Codegen lowers them somewhere; finding none means the search broke." >&2
    exit 1
fi

if [ "${VERBOSE:-0}" = 1 ]; then
    echo "intrinsics: $(echo $NAMES)"
    printf '%s\n' "$LOWERINGS" | sed "s|$ROOT/||"
fi

BAD=0
while IFS=$'\t' read -r file fn; do
    HITS=$(awk -v fn="$fn" '
        $0 ~ "^(pub )?fn " fn "\\(" { on = 1 }
        on { print }
        on && /^end[[:space:]]*$/ { exit }' "$file" \
        | sed -e 's|//.*||' | grep -oE '"[^"]*"' \
        | grep -oE '[A-Za-z_][A-Za-z0-9_]*\(' | tr -d '(' | sort -u || true)
    for h in $HITS; do
        if grep -qxF "$h" <<< "$STD_FNS"; then
            echo "✗ ${file#$ROOT/}: $fn emits the std/ function '$h' from a literal." >&2
            echo "    An intrinsic's std/ callee is read off src/intrinsics.blz (Intrinsic_std_callee)," >&2
            echo "    so the typechecker requires it in the caller's scope; add it to the row's std_calls." >&2
            BAD=1
        fi
    done
done <<< "$LOWERINGS"
exit $BAD
