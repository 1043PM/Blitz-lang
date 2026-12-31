#!/usr/bin/env bash
#
# A src/ FILE'S HEADER DESCRIBES THE FILE; ITS IMPORT LINES ARE ITS DEPENDENCIES.
#
# WHY. A file sees the prelude and its own imports, nothing else (R66),
# and the compiler holds the import list exact: a name from a file it does not
# import is E_NOT_IMPORTED, an import it names nothing from is E_UNUSED_IMPORT.
# Before that, a file split out of codegen.blz or typechecker.blz saw its host's
# names, so its header kept a hand-written "Requires (provided by the host)"
# list and a grep recipe to refresh it — a second copy of the dependency list
# that nothing checked. Once imports became per-file those headers described a
# mechanism that no longer existed, on 36 files, and nothing failed.
#
# WHAT. For every src/*.blz, the leading comment block (everything before the
# first line of code) must not:
#   - carry a `Requires` list — the import lines are the dependency list;
#   - call the file a FRAGMENT — every file is a module with its own scope.
# And every name its `Defines:` summary lists must be declared in the file
# (`fn`, `struct`, `union`, `enum`, `machine`, `resource`, generic or not), so
# the summary a reader relies on cannot name a function that was renamed or
# deleted. A Defines entry is any capitalized identifier in the list — a
# function (`TC_note_slot`) or a type (`DiagBuffer`). Prose is never read as a
# name: in the table form (`//   Name — what it does`) only the text before the
# dash is read, and a parenthesized note on one line (`(ASTNode.value_type)`)
# is skipped.
#
# NON-VACUITY. `--self-test` writes one header with a Requires list, one that
# says FRAGMENT, and one whose Defines names a missing function, each of which
# must be reported, plus a clean one that must pass. Run over the tree before
# these headers were rewritten, the scan reported a Requires list on 36 files,
# FRAGMENT on 38, and 11 Defines entries naming functions no file declares.
#
# Usage:
#   tools/lint_src_headers.sh [file.blz ...]     (default: src/*.blz)
#   tools/lint_src_headers.sh --self-test

set -u
SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

# One pass over every file; the Defines check needs each file's declarations,
# which follow its header, so it runs over all collected names at END.
scan() {
    awk '
    FNR == 1 { in_hdr = 1; in_defs = 0; table = 0 }
    {
        line = $0; file = FILENAME
        if (in_hdr && line !~ /^\/\// && line !~ /^[ \t]*$/) in_hdr = 0
        if (in_hdr) {
            if (line ~ /^\/\/[ \t]*Requires([ \t:(]|$)/) {
                printf "%s:%d: a Requires list — the import lines are the dependency list, and the compiler checks them (E_NOT_IMPORTED / E_UNUSED_IMPORT)\n", file, FNR
                bad = 1
            }
            if (line ~ /FRAGMENT/) {
                printf "%s:%d: FRAGMENT — every file is a module that sees the prelude and its own imports; describe what it defines\n", file, FNR
                bad = 1
            }
            if (line ~ /^\/\/ ?Defines/) in_defs = 1
            else if (in_defs && line !~ /^\/\/[ \t][ \t]/) in_defs = 0
            if (in_defs) {
                text = line
                if (index(text, " — ") > 0) { table = 1; text = substr(text, 1, index(text, " — ")) }
                else if (table) text = ""
                sub(/^\/\/ ?Defines:?/, "", text)
                gsub(/\([^)]*\)/, "", text)
                while (match(text, /[A-Z][A-Za-z0-9_]*[a-z0-9]/)) {
                    n++; nm[n] = substr(text, RSTART, RLENGTH); nf[n] = file; nl[n] = FNR
                    text = substr(text, RSTART + RLENGTH)
                }
            }
        }
        if (match(line, /^(pub )?(generic )?(fn|struct|union|enum|machine|resource) [A-Za-z0-9_]+/)) {
            d = substr(line, RSTART, RLENGTH); sub(/.* /, "", d); declared[file SUBSEP d] = 1
        }
    }
    END {
        for (i = 1; i <= n; i++)
            if (!((nf[i] SUBSEP nm[i]) in declared)) {
                printf "%s:%d: Defines names %s, which this file does not declare\n", nf[i], nl[i], nm[i]
                bad = 1
            }
        exit bad
    }
    ' "$@"
}

if [ "${1:-}" = "--self-test" ]; then
    tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
    printf '// Emits things.\n//\n// Requires (host-provided): CodeGen_emit\n\nfn Foo_a()\nend\n' > "$tmp/requires.blz"
    printf '// This is a FRAGMENT, not a standalone module.\n\nfn Foo_a()\nend\n' > "$tmp/fragment.blz"
    printf '// Defines: Foo_a, Foo_gone, FooType\n//   Foo_b — calls Foo_prose, which is text\n\nfn Foo_a()\nend\nfn Foo_b()\nend\n' > "$tmp/defines.blz"
    printf '// Emits things.\n//\n// Defines: Foo_a (reads ASTNode.value_type),\n//          Foo_b, FooType\n\nimport "src/x.blz"\n\nfn Foo_a()\nend\ngeneric fn Foo_b<T>()\nend\nstruct FooType\n    n: i64\nend\n' > "$tmp/clean.blz"
    out=$(scan "$tmp/requires.blz" "$tmp/fragment.blz" "$tmp/defines.blz" 2>&1)
    fail=0
    for want in "requires.blz:3: a Requires list" "fragment.blz:1: FRAGMENT" "defines.blz:1: Defines names Foo_gone" "defines.blz:1: Defines names FooType"; do
        grep -qF "$want" <<< "$out" || { echo "✗ lint_src_headers self-test: did not report '$want'"; fail=1; }
    done
    grep -q "Foo_prose" <<< "$out" && { echo "✗ lint_src_headers self-test: read table prose as a Defines name"; fail=1; }
    scan "$tmp/clean.blz" > "$tmp/clean.out" || { echo "✗ lint_src_headers self-test: a clean header was reported:"; cat "$tmp/clean.out"; fail=1; }
    [ $fail -eq 0 ] && echo "✓ lint_src_headers self-test"
    exit $fail
fi

if [ $# -eq 0 ]; then set -- "$SCRIPT_DIR"/src/*.blz; fi
if scan "$@"; then
    echo "✓ src/ headers: no Requires lists, every Defines entry declared"
else
    echo "✗ src/ headers: see above"
    exit 1
fi
