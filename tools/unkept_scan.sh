#!/usr/bin/env bash
#
# The marked frees of the compiler's source against what the dangling-pointer
# scan read at each of them.
#
# WHY THIS EXISTS. `unkept(x.reset())` is its author's word that nothing a
# callee kept of the arena is used after the free, and L015 takes it. In a
# release build nothing checks the word — and the compiler ships as one. What
# does check it for the compiler is the scan (tools/dangle_scan.sh): it reads
# every arena's memory for a pointer into an arena freed before it. So each
# `unkept` free written in src/ or std/ has a row in tools/unkept_scan.tsv: how
# many times the scan saw that free run over the corpus, and how many words it
# found still pointing into what the free gave up.
#
# WHAT THE GATE SAYS. `--check` (in `blz check`) fails on a marked free with no
# row, a row whose free the scan never saw run (the word was checked on
# nothing), a row with a word kept, and a row no free is written for. It reads
# two files and runs nothing: the scan is the weekly job's and the author's
# (`tools/dangle_scan.sh --corpus` rewrites the table from what it read, and
# fails on the same four).
#
# A row is keyed by the file, the function, the free as written and which of
# that function's frees with that text it is — not by its line, which moves
# with every edit above it.
#
# Usage (from the repository root):
#   tools/unkept_scan.sh --list             # the marked frees of src/ and std/
#   tools/unkept_scan.sh --check            # the table answers for each of them
#   tools/unkept_scan.sh --write <frees.tsv> <kept.tsv>   # (dangle_scan.sh) rewrite the table
#   tools/unkept_scan.sh --self-test        # the gate fails on each of the four
set -euo pipefail

REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO"
ROOTS="${UNKEPT_ROOTS:-src std}"
TABLE="${UNKEPT_TABLE:-tools/unkept_scan.tsv}"

# file, function, nth, free, line — one per `unkept(...)` in code: a comment or
# a string literal that spells the form is not one.
list() {
    # shellcheck disable=SC2086
    find $ROOTS -name '*.blz' -print0 | sort -z | xargs -0 -r awk '
        FNR == 1 { fn = "(top level)"; delete seen }
        {
            line = $0
            # Text in quotes, then a comment: neither is code.
            gsub(/"([^"\\]|\\.)*"/, "\"\"", line)
            sub(/\/\/.*/, "", line)
            if (match(line, /^(pub +)?(generic +)?fn +[A-Za-z_][A-Za-z_0-9]*/)) {
                fn = substr(line, RSTART, RLENGTH); sub(/^.*fn +/, "", fn)
            } else if (match($0, /^test +"([^"\\]|\\.)*"/)) {
                fn = substr($0, RSTART, RLENGTH); sub(/^test +/, "", fn)
            }
            rest = line
            while ((at = index(rest, "unkept(")) > 0) {
                before = at > 1 ? substr(rest, at - 1, 1) : " "
                rest = substr(rest, at)
                if (before ~ /[A-Za-z_0-9]/) { rest = substr(rest, 8); continue }
                depth = 0; text = ""
                for (i = 1; i <= length(rest); i++) {
                    c = substr(rest, i, 1)
                    if (c == "(") depth++
                    if (c == ")") { depth--; if (depth == 0) { text = substr(rest, 1, i); break } }
                }
                if (text == "") break
                key = fn SUBSEP text
                seen[key]++
                printf "%s\t%s\t%d\t%s\t%d\n", FILENAME, fn, seen[key], text, FNR
                rest = substr(rest, length(text) + 1)
            }
        }'
}

# EVIDENCE(memint-unkept): the table that each unkept free needs a row in
check() {
    [ -f "$TABLE" ] || { echo "✗ unkept scan: no $TABLE — run tools/dangle_scan.sh --corpus"; return 1; }
    local bad=0 n=0
    while IFS=$'\t' read -r file fn nth text _line; do
        n=$((n + 1))
        row=$(awk -F'\t' -v f="$file" -v g="$fn" -v k="$nth" -v t="$text" '$1 == f && $2 == g && $3 == k && $4 == t { print $5 "\t" $6 }' "$TABLE")
        if [ -z "$row" ]; then
            echo "✗ unkept scan: $file: \`$text\` in $fn has no row in $TABLE — the scan has not read this free. Run tools/dangle_scan.sh --corpus."
            bad=1; continue
        fi
        frees=${row%%$'\t'*}; kept=${row##*$'\t'}
        if [ "$frees" -lt 1 ]; then
            echo "✗ unkept scan: $file: \`$text\` in $fn ran 0 times under the scan — its word was checked on nothing. Give the corpus a program that reaches it, or write the free plain."
            bad=1
        fi
        if [ "$kept" -gt 0 ]; then
            echo "✗ unkept scan: $file: \`$text\` in $fn: the scan found $kept word(s) still pointing into what this free gave up — the word is false (build/dangle/summary.md after tools/dangle_scan.sh --corpus)."
            bad=1
        fi
    done < <(list)
    # A row no free is written for is a record of a free that is gone.
    while IFS=$'\t' read -r file fn nth text _frees _kept; do
        case "$file" in ''|'#'*) continue ;; esac
        if ! awk -F'\t' -v f="$file" -v g="$fn" -v k="$nth" -v t="$text" '$1 == f && $2 == g && $3 == k && $4 == t { found = 1 } END { exit !found }' < <(list); then
            echo "✗ unkept scan: $TABLE has a row for \`$text\` in $fn ($file), which is not written there — remove the row (tools/dangle_scan.sh --corpus rewrites the table)."
            bad=1
        fi
    done < "$TABLE"
    [ "$bad" -eq 0 ] || return 1
    echo "✓ unkept scan: $n marked free(s) in $ROOTS, each read by the scan with no word kept"
}

# <frees.tsv> <kept.tsv>: the scan's `unkept` lines (input, "unkept", at=…,
# frees=…) and its kept words, whose last field is the free they point into.
write() {
    local frees_tsv=$1 kept_tsv=$2
    # The scan names a free by its line in the source the compiler was built
    # from. A source edited since has other lines, and its frees would read 0.
    while IFS=$'\t' read -r file _fn _nth text line; do
        grep -qF "\"$text at $file:$line\"" build/output.c \
            || { echo "✗ unkept scan: build/output.c does not have \`$text\` at $file:$line — the compiler was not built from this source. Run blz rebuild, then the scan."; return 1; }
    done < <(list)
    {
        echo "# The frees written \`unkept(...)\` in src/ and std/, as tools/dangle_scan.sh --corpus read them:"
        echo "# file, function, which of that function's frees with this text, the free, the times the scan"
        echo "# saw it run, the words it found pointing into what the free gave up. Written by the scan"
        echo "# (tools/unkept_scan.sh --write); \`blz check\` reads it (--check). Do not edit by hand."
        while IFS=$'\t' read -r file fn nth text line; do
            # The site as the compiler names it in the emitted program: the
            # free, the file as it was compiled, the line.
            site="$text at $file:$line"
            frees=$(awk -F'\t' -v s="at=$site" '$3 == s { split($4, f, "="); n += f[2] } END { print n + 0 }' "$frees_tsv")
            kept=$(awk -F'\t' -v s="unkept=$site" '$NF == s { n++ } END { print n + 0 }' "$kept_tsv")
            printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$file" "$fn" "$nth" "$text" "$frees" "$kept"
        done < <(list)
    } > "$TABLE.new"
    mv "$TABLE.new" "$TABLE"
    # Two frees the runtime names alike would share their counts.
    dup=$(list | awk -F'\t' '{ print $4 " at " $1 ":" $5 }' | sort | uniq -d)
    [ -z "$dup" ] || { echo "✗ unkept scan: two marked frees on one line share the site name the runtime gives them: $dup"; return 1; }
}

self_test() (
    local d; d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
    mkdir -p "$d/src"
    cat > "$d/src/a.blz" <<'BLZ'
// unkept(x.reset()) in a comment is not a free
fn f(a: *Arena)
    println("unkept(a.reset())")
    unkept(a.reset())
end
fn g(t: *T)
    defer unkept(t.walk.destroy())
end
BLZ
    local roots="$d/src" table="$d/t.tsv" out
    got=$(UNKEPT_ROOTS="$roots" "$0" --list | cut -f2-4 | tr '\t' '|' | tr '\n' ' ')
    [ "$got" = "f|1|unkept(a.reset()) g|1|unkept(t.walk.destroy()) " ] || { echo "✗ unkept scan self-test: the list read \"$got\""; return 1; }
    row() { printf '%s\t%s\t1\t%s\t%s\t%s\n' "$d/src/a.blz" "$1" "$2" "$3" "$4"; }
    expect_fail() { # <what> <needle>
        if out=$(UNKEPT_ROOTS="$roots" UNKEPT_TABLE="$table" "$0" --check 2>&1); then echo "✗ unkept scan self-test: the gate passed on $1"; return 1; fi
        grep -q "$2" <<< "$out" || { echo "✗ unkept scan self-test: on $1 the gate did not say \"$2\": $out"; return 1; }
    }
    { row f 'unkept(a.reset())' 12 0; row g 'unkept(t.walk.destroy())' 3 0; } > "$table"
    UNKEPT_ROOTS="$roots" UNKEPT_TABLE="$table" "$0" --check >/dev/null || { echo "✗ unkept scan self-test: the gate failed on a table that answers for every free"; return 1; }
    { row f 'unkept(a.reset())' 12 0; } > "$table"
    expect_fail "a free with no row" "has no row"
    { row f 'unkept(a.reset())' 12 0; row g 'unkept(t.walk.destroy())' 0 0; } > "$table"
    expect_fail "a free the scan never saw run" "ran 0 times"
    { row f 'unkept(a.reset())' 12 2; row g 'unkept(t.walk.destroy())' 3 0; } > "$table"
    expect_fail "a word kept" "the word is false"
    { row f 'unkept(a.reset())' 12 0; row g 'unkept(t.walk.destroy())' 3 0; row h 'unkept(b.reset())' 1 0; } > "$table"
    expect_fail "a row no free is written for" "which is not written there"
    echo "✓ unkept scan self-test: the gate fails on a free with no row, on one never run, on a word kept and on a stale row"
)

case "${1:-}" in
    --list) list ;;
    --check) check ;;
    --write) write "$2" "$3" ;;
    --self-test) self_test ;;
    *) sed -n '2,31p' "$0"; exit 2 ;;
esac
