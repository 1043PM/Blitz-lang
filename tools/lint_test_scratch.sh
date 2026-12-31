#!/usr/bin/env bash
# lint_test_scratch.sh — a test's scratch files are private to its run.
#
# Two checkouts running the suite at once run the same tests at the same moment.
# A test that wrote `/tmp/blitz_test_scratch.txt` read the other run's file,
# or had it removed under it — a failure that depends on what else the machine is
# doing, and so cannot be reproduced on demand. A test's scratch location is a
# directory made for that run alone:
#   * a test binary (any file with a `test` block) makes one before its first
#     test and points TMPDIR at it (__blitz_test_tmp_init in lib/preamble.h), so
#     `OS.getenv(arena, "TMPDIR")` is private however the binary is launched;
#   * the suite runner gives every test program its own TMPDIR as well, which
#     covers the golden-output programs that have no `test` block;
#   * a shell test makes its own with `mktemp -d "${TMPDIR:-/tmp}/…XXXXXX"`.
# A fixed path under /tmp bypasses all three, so it is rejected wherever a test
# can write one: every .blz and .sh under test/, and every in-module test file
# (a src/ or std/ .blz with a column-0 `test "` block — found by content, the
# same way the runner and the compiler find them). In a .blz, comments are
# stripped and string literals are kept; in a .sh, `#` comments are stripped,
# and `/tmp` is accepted only as the `${TMPDIR:-/tmp}` fallback.
#
# Usage: tools/lint_test_scratch.sh [repo-root]   (exit 1 on a violation)
set -euo pipefail
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
if [ ! -d "$ROOT/test" ]; then
    echo "✗ lint_test_scratch: $ROOT/test does not exist — the suite moved; update this gate." >&2
    exit 1
fi

BLZ_FILES=()
SH_FILES=()
while IFS= read -r -d '' f; do BLZ_FILES+=("$f"); done < <(find "$ROOT/test" -type f -name '*.blz' -print0)
while IFS= read -r -d '' f; do SH_FILES+=("$f"); done < <(find "$ROOT/test" -type f -name '*.sh' -print0)
for dir in "$ROOT/src" "$ROOT/std"; do
    [ -d "$dir" ] || continue
    while IFS= read -r -d '' f; do BLZ_FILES+=("$f"); done < <(grep -rlZ --include='*.blz' -E '^test "' "$dir" || true)
done
# The suite has hundreds of test files; finding a handful means the discovery
# broke, and a broken discovery would check nothing in silence.
if [ "${#BLZ_FILES[@]}" -lt 100 ] || [ "${#SH_FILES[@]}" -lt 10 ]; then
    echo "✗ lint_test_scratch: found only ${#BLZ_FILES[@]} .blz and ${#SH_FILES[@]} .sh test files — the discovery broke." >&2
    exit 1
fi

# .blz: drop // comments outside string literals, keep everything else.
BAD=$(awk '{ line = $0; c = ""; n = length($0); i = 1; q = 0
             while (i <= n) {
                 ch = substr($0, i, 1)
                 if (q) {
                     c = c ch
                     if (ch == "\\") { c = c substr($0, i + 1, 1); i += 2; continue }
                     if (ch == "\"") q = 0
                     i++; continue
                 }
                 if (substr($0, i, 2) == "//") break
                 if (ch == "\"") q = 1
                 c = c ch; i++
             }
             if (c ~ /\/tmp(\/|")/) print FILENAME ":" FNR ": " line }' "${BLZ_FILES[@]}")
# .sh: drop a # comment that starts a word, then accept /tmp only as the
# ${TMPDIR:-/tmp} fallback.
BAD_SH=$(awk '{ line = $0; c = $0
                sub(/(^|[ \t])#.*/, "", c)
                gsub(/:-\/tmp/, "", c)
                if (c ~ /\/tmp([\/"'"'"' ]|$)/) print FILENAME ":" FNR ": " line }' "${SH_FILES[@]}")
ALL=$(printf '%s\n%s\n' "$BAD" "$BAD_SH" | grep -v '^$' | sed "s|^$ROOT/||" || true)

if [ -n "$ALL" ]; then
    echo "✗ A test writes a fixed path under /tmp (two runs of the suite at once share it):"
    while IFS= read -r hit; do
        echo "    $hit"
    done <<< "$ALL"
    echo "    In a .blz, build the path from OS.getenv(arena, \"TMPDIR\") — the harness made that directory for this run."
    echo "    In a .sh, make a directory with mktemp -d \"\${TMPDIR:-/tmp}/<name>.XXXXXX\"."
    exit 1
fi
exit 0
