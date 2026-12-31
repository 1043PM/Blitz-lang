#!/usr/bin/env bash
# lint_runtime_stop.sh — every runtime stop goes through the one stop.
#
# A stop the runtime makes — an arena past its hard cap, a growth cap under
# OomPolicy.Abort, a malloc the system refused, R001 — has two readers: stderr, and,
# inside a `test` block's isolated child process, the harness, which prints the
# reason as that test's FAILED line and matches it against `stops "<text>"`.
# Only __blitz_overflow_abort (and __blitz_stopf, which formats into it) reaches
# both. A site that wrote its own fprintf(stderr, …) and called exit() left the
# harness `exited with status 1 before the test finished` and nothing else, while
# the reason went to a stream the test report never shows.
#
# So a process-ending call (exit, _exit, _Exit, quick_exit, abort) anywhere in
# lib/preamble*.h must say on its own line why it is not a stop:
#     exit(1);  // ends-process: <reason>
# The ones that are not: the stop itself, a test child that has reported its
# outcome, and `?` in main (an Error the program chose to return). Comments —
# line and block — are stripped before the call is looked for, so prose naming
# exit() does not count, and a marker in a comment is the only way to pass.
#
# The process-ending calls are found, not listed: every call of those names in
# the runtime headers, whichever function it sits in. Calls that end a THREAD
# (pthread_exit, longjmp) are lint-preamble's other gate.
#
# Usage: tools/lint_runtime_stop.sh [repo-root]   (exit 1 on a violation)
set -euo pipefail
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
shopt -s nullglob
HEADERS=("$ROOT"/lib/preamble*.h)
if [ "${#HEADERS[@]}" -eq 0 ]; then
    echo "✗ lint_runtime_stop: no lib/preamble*.h under $ROOT — the runtime is gone, not merely moved." >&2
    exit 1
fi

# The stop itself must exist: if it were renamed, the sites calling it would
# fail to compile, but this gate would go on passing marker-only lines — say so
# instead of checking against a stop that is not there.
if ! grep -qE '__blitz_overflow_abort\(const char\* site\)' "${HEADERS[@]}"; then
    echo "✗ lint_runtime_stop: __blitz_overflow_abort is defined in no lib/preamble*.h — the stop moved; update this gate." >&2
    exit 1
fi

# A small C scanner, so a `/*` inside a // comment or a string literal is not
# taken for a block comment (the first draft did exactly that, and stopped
# seeing three sites below a line of prose mentioning `std/*.blz`). It keeps
# code and drops comments; string and char literals are kept as written.
BAD=$(awk 'FNR == 1 { inblk = 0 }
           { line = $0; c = ""; n = length($0); i = 1; q = ""
             while (i <= n) {
                 ch = substr($0, i, 1); two = substr($0, i, 2)
                 if (inblk) { if (two == "*/") { inblk = 0; i += 2 } else i++; continue }
                 if (q != "") {
                     c = c ch
                     if (ch == "\\") { c = c substr($0, i + 1, 1); i += 2; continue }
                     if (ch == q) q = ""
                     i++; continue
                 }
                 if (two == "//") break
                 if (two == "/*") { inblk = 1; c = c " "; i += 2; continue }
                 if (ch == "\"" || ch == "\047") q = ch
                 c = c ch; i++
             }
             if (c ~ /(^|[^A-Za-z0-9_])(exit|_exit|_Exit|quick_exit|abort)[ \t]*\(/ && line !~ /\/\/ ends-process: [^ ]/)
                 print FILENAME ":" FNR ": " $0 }' "${HEADERS[@]}" | sed "s|^$ROOT/||")

# EVIDENCE(errors-runtime-exit): refuses an unmarked process-ending call in lib/preamble*.h
if [ -n "$BAD" ]; then
    echo "✗ A runtime site that ends the process without the stop (its reason never reaches a test's FAILED line):"
    while IFS= read -r hit; do
        echo "    $hit"
    done <<< "$BAD"
    echo "    Call __blitz_stopf(\"<reason>\", …) instead, or mark the line \`// ends-process: <why this is not a stop>\`."
    exit 1
fi
exit 0
