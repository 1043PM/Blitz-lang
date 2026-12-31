#!/usr/bin/env bash
#
# EVERY FORM A SYNTAX DIAGNOSTIC TEACHES COMPILES — the checking half.
#
# WHY. A structural parse error (E_SYNTAX, E_MISSING_END) names the construct
# the parser was reading and that construct's canonical form, read from the one
# table in src/construct.blz: `expected `)` in a call's arguments, found `;` —
# the form is `f(a, b)``. The author is told to write that form, so a form that
# does not compile is worse than none: it sends the reader from one error to
# the next. The table is prose inside string literals, which no other gate reads
# (doc_snippets.sh reads ```blitz blocks; the spelling scan reads call sites).
#
# WHAT. Every backticked fragment in Construct_form() must appear VERBATIM in
# the code of test/test_construct_forms.blz, which the suite compiles and runs.
# A form that retires breaks that file's build; a form reworded in the table
# without the fixture following fails here. The fragments are read off the
# function, never listed in this script — a list here would be a second copy of
# the table, the shape that lets two copies drift.
#
# NON-VACUITY. `--self-test` runs the extraction on a two-row probe and requires
# the one fragment the probe's fixture lacks to be reported.
#
# Usage: tools/lint_construct_forms.sh [--self-test]
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"

# The backticked fragments of Construct_form() in <file>, unescaped, one per line.
fragments() {
    awk '/^fn Construct_form\(/{inside=1} inside{print} inside&&/^end$/{exit}' "$1" \
        | grep -oE '`[^`]+`' | sed -e 's/^`//' -e 's/`$//' -e 's/\\"/"/g' | sort -u
}

# The fixture's CODE: every line with its `//` comment removed, so a fragment
# quoted in a comment does not count as demonstrated.
fixture_code() {
    sed -e 's|[[:space:]]*//.*$||' "$1"
}

check() {  # check <table.blz> <fixture.blz> -> prints each missing fragment
    local table="$1" fixture="$2" code
    code="$(fixture_code "$fixture")"
    while IFS= read -r frag; do
        [ -n "$frag" ] || continue
        if ! grep -qF -- "$frag" <<< "$code"; then
            printf '%s\n' "$frag"
        fi
    done < <(fragments "$table")
}

if [ "${1:-}" = "--self-test" ]; then
    tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
    printf 'fn Construct_form(c: Construct) -> ConstructForm\n    match c\n        case Construct.A => return ConstructForm { name: "a", shape: "`f(a, b)` and `import \\"std/math.blz\\"`" }\n        case Construct.B => return ConstructForm { name: "b", shape: "`v[i]`" }\n    end\nend\n' > "$tmp/t.blz"
    printf 'import "std/math.blz"\nfn g() -> i64\n    return f(a, b)   // v[i]\nend\n' > "$tmp/f.blz"
    out="$(check "$tmp/t.blz" "$tmp/f.blz")"
    if [ "$out" = 'v[i]' ]; then
        echo "self-test: a fragment only a comment demonstrates is reported, demonstrated ones pass ✓"
        exit 0
    fi
    echo "self-test: FAILED — reported:"; echo "$out"
    exit 1
fi

TABLE="$REPO/src/construct.blz"
FIXTURE="$REPO/test/test_construct_forms.blz"
for f in "$TABLE" "$FIXTURE"; do
    [ -f "$f" ] || { echo "✗ construct-forms lint: $f not found"; exit 1; }
done
n="$(fragments "$TABLE" | wc -l)"
if [ "$n" -eq 0 ]; then
    echo "✗ construct-forms lint: no fragments found in Construct_form() — was it renamed?"
    exit 1
fi
# EVIDENCE(ast-construct): the canonical forms are checked
missing="$(check "$TABLE" "$FIXTURE")"
if [ -n "$missing" ]; then
    echo "✗ construct-forms lint: forms the construct table teaches that test/test_construct_forms.blz does not demonstrate:"
    printf '%s\n' "$missing" | sed 's/^/    `/; s/$/`/'
    echo "  Write each one, verbatim, into the fixture's code (it must compile), or change the table's form."
    exit 1
fi
echo "✓ all $n forms the construct table teaches compile (test/test_construct_forms.blz)"
